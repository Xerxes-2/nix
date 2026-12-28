# ===== overtick Screeps 私服 =====
{
  config,
  pkgs,
  inputs,
  ...
}:
{
  imports = [ inputs.overtick.nixosModules.overtick ];

  # 自己的 Screeps 引擎私服。只给 tailnet 里的朋友玩：上游文档明确说连接不加密、
  # 谁连得上谁就能注册，所以绝不开公网；不用 openFirewall（它放行所有网卡）。
  services.overtick = {
    enable = true;
    # 绑 0.0.0.0 是为了收 tailscale0 的流量：tailnet IP 动态分配，写不进 bind；
    # 真正的门是下面那条 firewall 接口规则，公网网卡没有放行 21025。
    address = "0.0.0.0";
    # sops steam-key：内容必须是 environmentFile 格式的 `STEAM_KEY=...` 一行。
    # 没拿到键时日志第一行是 steam=false，登录报 authentication method is not supported。
    environmentFile = config.sops.secrets."steam-key".path;
    # 保持模块默认 settings = { sector = true; director = true; tick-ms = 1000; }。
    # 要统一开局时间就加 start-at（注意设任何一项都会替换掉这三个默认值）。
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ 21025 ];

  # 0.2.0 起 `overtick admin backup` 在服务运行时做一致性备份（docs/SERVER.md 禁止
  # 手抄运行中的 --db），不用再停服。备份里有全部 token，目录 0700 + UMask 0077。
  # 命令经 <db>.admin/socket，socket 属于 DynamicUser，root 才连得上，所以跑 root。
  systemd.tmpfiles.rules = [ "d /var/backup/overtick 0700 root root -" ];

  systemd.services.backup-overtick = {
    description = "overtick 世界备份（admin backup，服务不停）";
    requires = [ "overtick.service" ];
    after = [ "overtick.service" ];
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
    script = ''
      set -eu
      # /var/lib/overtick 是服务运行时才有的 symlink，admin 只在服务活着时可用
      ${config.services.overtick.package}/bin/overtick admin \
        --db /var/lib/overtick/world.redb \
        backup /var/backup/overtick/world.redb
    '';
  };

  systemd.timers.backup-overtick = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "02:40"; # 赶在 restic 03:00（+30m 随机延迟）之前结束
      Persistent = true;
    };
  };
}
