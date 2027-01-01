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
    # 写 settings 会整体替换模块默认值（sector/director/tick-ms），所以默认项照抄。
    # sectors 用字符串 "WxH"：4x4 = 16 个 sector，每个 10x10 房间，外加跨区连接带
    # （width = sx*10+1），共 41x41 = 1681 房间、16 个 center；默认单 sector 只有 100。
    # 地图 flag 只对新世界生效，改这里必须同时删掉旧 world.redb 才会重生成。
    # 不再开 wasm-only：JS bot 自 0.2.11 起各自独立进程 + 资源上限，崩了只损失
    # 一个 bot 的一 tick；玩家可以上传 JS、用 console 和改 Memory。
    settings = {
      sectors = "4x4";
      # 赛季 12 规则对齐现网（trader 计分、stronghold 战利品 1/5、keeper 每 50 tick 重读路径、
      # highway keeper lair 进地图——0.2.16 起对已有旧世界也会补上 lairs）。
      season12 = true;
      director = true;
      # 500ms = 2 tick/s（官方 1000ms）；实测引擎 ~20ms/tick，一半预算仍绰绰有余
      tick-ms = 500;
      # 每个玩家每 tick 的 Game.cpu.limit（官方是 20，私服给到 100 方便写 bot）
      cpu-limit = 100;
      # 0.2.29 起 --start-at 只对**新世界**生效并记在数据库里（重启换/删参数都不改）。
      # 本世界 2026-12-29 20:00 AEDT 已开局，所以这里不再写 start-at；
      # 以后开新世界统一开局用 `overtick admin new-world --start-at ...`，或就地 `admin pause`。
      # 回放落盘：默认只在内存留最近 64MiB，重启就没；写盘后 4x4 图、20 个
      # 活跃房间、1 tick/s 约 1GB/天（上游估），剩 <1GiB 时自动停写。放在
      # StateDirectory 里（/var/lib/private/overtick/history，0700，DynamicUser 可写）；
      # `backup` 不复制它，需要长期留就手动拷到 /var/backup/overtick。
      # @varlib 会被 snapper 每小时快照，7 天内的旧回放会被快照钉住空间。
      history-dir = "/var/lib/overtick/history";
      # 朋友都注册完了，关掉注册（0.2.0+ 的 --closed-registration）。
      # admin 的 `registration closed` 只管到下次重启，所以写进配置持久化。
      closed-registration = true;
    };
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
      # /var/lib/overtick 是服务运行时才有的 symlink，admin 只在服务活着时可用。
      # admin backup 拒绝覆盖已存在的文件（File exists），所以先写 .new 再原子替换；
      # 备份失败时旧的 world.redb 保持不变。
      new=/var/backup/overtick/world.redb.new
      rm -f "$new"
      ${config.services.overtick.package}/bin/overtick admin \
        --db /var/lib/overtick/world.redb \
        backup "$new"
      mv -f "$new" /var/backup/overtick/world.redb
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
