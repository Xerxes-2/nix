# ===== vnstat：本机的每日 / 每月流量历史 =====
{ ... }:
{
  # 内核的网卡计数器重启即清零，OCI 控制台的图又不按日 / 月汇总，
  # 核对每月出站额度得有一份自己的累计账。
  services.vnstat = {
    enable = true;
    settings = {
      # virtio 网卡不报速率（/sys/class/net/enp0s6/speed 是 -1），自动探测失败后
      # 退回默认的 1000 Mbit；超过上限的采样会被 vnstat 当成计数器异常整段丢弃。
      # A1.Flex 每 OCPU 给 1 Gbps，本机 4 OCPU，默认值会在跑满时漏记。
      MaxBandwidth = 10000;
    };
  };
}
