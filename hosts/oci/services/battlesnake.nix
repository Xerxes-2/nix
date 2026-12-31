# ===== battlesnake（自己的 Battlesnake 蛇，Rust）=====
{ inputs, ... }:
{
  # 2026-12 暂停：让出 oci CPU 给 overtick 私服（平时也占约 1% 单核 + 120MB）。
  # 只写 enable = false 还不够：ntfy.nix 的 monitoredUnits 会遍历着给每个名字挂
  # OnFailure，把已关闭的 battlesnake 复活成一个没有 ExecStart 的空 unit，switch 时
  # systemd 拒绝启动导致整个 switch 失败（NOPERMISSION）。所以不 import 模块 + 从
  # monitoredUnits 撤掉名字（unit 和 8100 防火墙规则随之消失）。
  # 复活：恢复下面 import + services 块，再 switch；Oracle VCN 的 TCP 8100 规则是手动的，
  # 顺便确认还在。当时的配置：
  #   imports = [ inputs.battlesnake.nixosModules.default ];
  #   services.battlesnake = {
  #     enable = true;
  #     host = "0.0.0.0";
  #     # 8000 被 SillyTavern 占了
  #     port = 8100;
  #     openFirewall = true;
  #   };
  # 无状态 HTTP 服务：Battlesnake 引擎（GCP us-west1）每回合 POST /move，回一个方向，
  # 超时 500ms 含网络。直连公网 http://152.67.123.41:8100，**不走 cloudflared 隧道**：
  # 免费套餐的请求会被 Cloudflare 内部转到 LHR/AMS/BOS 这些远处机房处理（CF-RAY 可见），
  # 再进悉尼的隧道，实测 cfOrigin 640–1000ms，整回合超时。直连 us-west1 → oci ping 约 165ms。
  # 纯 HTTP 不上 TLS：没有状态和秘密可保护，TLS 握手却要多付跨太平洋往返。
  # 隧道的 https://snake.xerxes2.com（→ localhost:8100，不套 Access）留着给自己 curl 调试。
  #
  # 除了这里的 NixOS 防火墙，Oracle 控制台 VCN 的 security list 也要放行 TCP 8100。
  #
  # 程序默认开着天梯 A/B（game id 首位奇偶分组，见蛇仓库 Sessions.fs）：对照新旧权重
  # （Standard 自 0.7.4、Duels 自 0.7.5）。有结论后设
  # systemd.services.battlesnake.environment.SNAKE_AB = "0" 关掉。
}
