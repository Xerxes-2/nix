# ===== overtick-blackbox（Screeps wire 黑匣子采集器）=====
{
  lib,
  pkgs,
  inputs,
  ...
}:
{
  imports = [ inputs.overtick.nixosModules.overtick-blackbox ];

  services.overtick-blackbox = {
    enable = true;
    # TODO revisit: 上游给 mkBlackbox 加 doCheck=false（对齐 mkServer）后删掉这个 override。
    #   check: 升级 overtick 时看其 flake.nix 的 mkBlackbox 是否已带 doCheck=false
    #   then:  删除这里的 package 覆盖，直接用模块默认包
    #   last:   2026-12, 0.2.9 的 mkBlackbox 仍会跑测试，Nix 沙箱无系统 CA 证书，
    #           两个新加的 screeps 网络测试 panic（rustls No CA certificates）。
    package =
      inputs.overtick.packages.${pkgs.stdenv.hostPlatform.system}.overtick-blackbox.overrideAttrs
        (old: {
          doCheck = false;
        });
    # 必须与 bot 的 declarations.blackbox.room 一致：bot 把 wire 帧压缩塞进这个房间的
    # RoomVisual，采集器订阅 room:<shard>/<room> 频道收。
    sinkRoom = "W0N0";
    # 上游模块用 LoadCredential 读它，给 sops-nix 的 /run/secrets 路径即可。
    # 写成字符串而不是 nix path，否则路径会被复制进 world-readable 的 /nix/store
    # （虽然 sops-nix 挂的也是路径字符串，这里显式保持字符串）。
    tokenFile = "/run/secrets/screeps-token";
    # 数据只是 7 天 / 2GiB 滚动的调试档案，不是服务状态：放 @cache，
    # 不进 snapper 每小时快照（否则旧 parquet 被快照钉住、bees 白扫），
    # 也不进 restic（restic.nix 的 paths 没列它）。
    dataDir = "/var/cache/overtick-blackbox";
    # 只读查询端点（/health /index /slice /terrain），给本机排查和 SSH 隧道用。
    # 没有鉴权，所以只绑回环，别开防火墙也别挂 cloudflared 公开出去。
    httpListen = "127.0.0.1:9140";
  };

  # 上游模块把 StateDirectory 写死成 overtick-blackbox（=> /var/lib），我们没有状态要放
  # 那儿；关掉它，改用 CacheDirectory 让 systemd 给 DynamicUser 建
  # /var/cache/overtick-blackbox 并 chown。
  systemd.services.overtick-blackbox.serviceConfig = {
    StateDirectory = lib.mkForce [ ];
    CacheDirectory = "overtick-blackbox";
  };
}
