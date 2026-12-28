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

  # redb 运行中拷贝可能损坏（docs/SERVER.md 要求停服再备份）。每天停服几秒做
  # 一次原子拷贝，restic 03:00 收走这个目录；中途失败也要把服务器拉回来。
  systemd.tmpfiles.rules = [ "d /var/backup/overtick 0700 root root -" ];

  systemd.services.backup-overtick = {
    description = "overtick 世界离线备份（停服拷贝 world.redb）";
    path = [
      pkgs.coreutils
      pkgs.systemd
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -eu
      systemctl stop overtick.service
      trap 'systemctl start overtick.service' EXIT
      # DynamicUser 的 StateDirectory 实现在 /var/lib/private 下
      src=/var/lib/private/overtick/world.redb
      if [ -f "$src" ]; then
        install -m 0600 "$src" /var/backup/overtick/world.redb.new
        mv -f /var/backup/overtick/world.redb.new /var/backup/overtick/world.redb
      fi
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
