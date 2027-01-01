# nixcfg — 多机 Nix 配置

三个部署目标，全部由 `flake.nix` 声明式管理：

| 目标 | 是什么 | 怎么管 |
|---|---|---|
| `oci` | Oracle Cloud 的 aarch64 服务器 | NixOS + Home Manager |
| `asahi` | 14" MacBook Pro (M2 Pro) 上的 Asahi Linux | NixOS + Home Manager |
| `XueMacBook-Pro` | **同一台 MacBook 的 macOS 侧** | nix-darwin + Home Manager |

`asahi` 和 `XueMacBook-Pro` 是同一台物理机器的两个系统——Asahi Linux 必须与 macOS 双启动，
所以 macOS 那边也用 nix-darwin（Determinate Nix）管起来：系统级 GUI 应用、字体、
homebrew（tap/formula/cask 全部声明式）、macOS defaults，外加作为模块运行的
Home Manager，共用 `modules/home/cli.nix` 那套 CLI 工具。

**不要再用 `nix profile install nixpkgs#xxx` 散装**，否则机器状态会漂移。

## 仓库位置与版本控制

两台 NixOS 机器上都在 **`/etc/nixos`**，macOS 侧在 **`~/.config/nix`**，
都用 **jj**（colocated，git 作为后端）。所有改动走 jj、git 只读——
具体约定（为什么 git HEAD 是 detached、提交信息格式、新文件快照）见 `AGENTS.md`。

## 结构

```
├── flake.nix               # 入口：定义 oci / asahi / macmini / XueMacBook-Pro
├── hosts/oci/
│   ├── configuration.nix   # NixOS 入口，imports 下面的模块
│   ├── boot.nix filesystems.nix network.nix users.nix packages.nix
│   ├── services/           # wakapi / sillytavern / vaultwarden / ntfy / restic / cloudflared / chive / lazycreep / battlesnake / overtick / overtick-blackbox / oracle-cloud-agent / vnstat / misc
│   ├── home.nix            # ubuntu 用户的 Home Manager（含 dufs、Rex）
│   ├── sillytavern.yaml    # SillyTavern 配置（无机密，进 git）
│   └── chive.toml          # chive 虚拟仓配置（无机密，进 git）
├── hosts/asahi/
│   ├── configuration.nix   # NixOS 入口，imports 下面的模块
│   ├── hardware-configuration.nix   # 生成的，别手改
│   ├── filesystems.nix     # btrfs 压缩/挂载选项，叠加在上面那份之上
│   ├── power.nix           # zswap / 电池上限 / 电源键 / systemd-oomd
│   ├── dualboot.nix        # 切回 macOS、同步 macOS 的蓝牙/Wi-Fi 凭据
│   ├── gui.nix             # Umbriel + noctalia-greeter + 音频 + 字体 + Widevine
│   ├── display.nix         # 内屏刘海几何的唯一真相，缩放改这里
│   ├── input.nix           # fcitx5 双拼
│   ├── steam.nix           # 原生 muvm/FEX Steam 和桌面入口
│   ├── umbriel/            # config.nix + 上游软件 Gamma 的连接补丁
│   ├── home.nix            # xerxes2 用户的 Home Manager，含 noctalia 的 config.toml
│   └── steam/              # 原生 Steam 使用文档，见其 README
├── hosts/macmini/          # Mac mini Mid 2011 Server，无头，见「Mac mini」
│   ├── configuration.nix   # 网络 / ssh / 用户 / nix
│   ├── hardware.nix        # 引导、驱动（b43-ht Wi‑Fi，wl 备用启动项）、bcachefs 池
│   ├── wifi-re.nix         # mmiotrace 启动项（抓 wl 的寄存器访问）
│   └── home.nix
├── hosts/darwin/
│   ├── configuration.nix   # nix-darwin 入口：GUI 应用、字体、homebrew、defaults
│   └── home.nix            # xerxes2 用户的 Home Manager（fish/starship/git/gpg…）
├── modules/
│   ├── home/cli.nix        # 跨机器共享的 CLI 工具集
│   ├── btrfs-tools.nix     # btdu + xsz，两台 NixOS 共用（系统级，Linux only）
│   └── unfree.nix          # unfree 包白名单
├── scripts/
│   └── flake-update.sh     # 更新 flake.lock 并把改了什么写进提交信息
└── secrets/oci.yaml        # sops 加密的秘密
```

## btrfs 子卷布局

**oci**（`/dev/sda1`，全部 `noatime,compress-force=zstd:3,discard=async`）：

| 子卷 | 挂载点 | 快照 | 备注 |
|---|---|---|---|
| `@` | `/` | — | 可从 flake 重建，不值得快照 |
| `@nix` | `/nix` | — | store，全盘最大且完全可复现 |
| `@varlib` | `/var/lib` | snapper `varlib` | vaultwarden / wakapi / SillyTavern / ntfy 的状态，以及 chive 的账本 |
| `@home` | `/home` | snapper `home` | dufs-data |
| `@log` | `/var/log` | — | journald 限 500M |
| `@cache` | `/var/cache` | — | chive 的 aggTrades 缓存（数 GB，可重下，故不快照不备份） |
| `@tmp` | `/var/tmp` | — | `/tmp` 是 tmpfs，不在盘上 |

快照保留：每小时一张，留 6 小时 + 7 天。克制是因为 bees 去重开销随快照数增长，
且快照会钉住已删数据。异地备份是另一层（restic → OCI Object Storage）。

**asahi**：`@` / `@home` / `@nix`，`compress-force=zstd:1`（等级选型的实测数据写在
`hosts/asahi/filesystems.nix` 的注释里）。无快照。

### 看空间到底被谁占了

`df` 和 `du` 在这上面都会骗人：`du` 不知道 extent 被多个子卷共享，`df` 只给全盘
数字，两者都不看压缩。两个工具装在 `modules/btrfs-tools.nix`：

- `btdu` —— 采样式统计「谁占了空间」，交互式钻目录树，找占地大户
- `xsz` —— 精确核算一组文件的实际占用，把压缩、reflink、被部分覆盖的 extent 都算进去；
  在子卷根上加 `-t` 直接扫 tree，比走目录层级快很多

具体例子：上面那次子卷重排后删掉 `@` 里的老 `/nix`，`df` 几乎没变——因为拷贝是
reflink 的，extent 还被 `@nix` 引用着。这种「删了但没释放」只有 `xsz` 能说清。

两个都得以 root 跑（btrfs 的 SEARCH_V2 ioctl 要 CAP_SYS_ADMIN），所以走
`environment.systemPackages` 而不是 `home.packages`——后者落在
`/etc/profiles/per-user/<user>/bin`，那不在 root 的 PATH 里，`sudo -i` 或 `su -`
之后就找不到命令。`sudo xsz` 能用只是因为这两台没配 `secure_path`。

`xsz` 不在 nixpkgs 里，从第三方 flake 进来（`inputs.xsz`），只出 Linux，所以也没放进
darwin 也在用的 `modules/home/cli.nix`。

`btdu` 还要求路径挂在 `subvolid=5`（顶层子卷）上，直接对 `/` 跑会被拒。

### 引导卷扩容

在 OCI 控制台把引导卷调大之后，只需重启一次，剩下的全自动：`boot.growPartition`
（`hosts/oci/boot.nix`）跑 `growpart /dev/sda 1` 把根分区推到盘尾，`/` 上的
`autoResize`（`hosts/oci/filesystems.nix`）挂的 `x-systemd.growfs` 再把 btrfs 撑满。
不用手工 `growpart` + `btrfs filesystem resize max`。两处都抄自上游
`nixos/modules/virtualisation/oci-common.nix`。

能这么省事是因为根分区 `sda1` 物理上就在盘尾（`sda15` ESP、`sda16` `/boot` 排在它
前面，这是 Ubuntu cloud image 的布局）。核对办法：

```bash
for p in /sys/block/sda/sda*; do echo "$p start=$(cat $p/start) size=$(cat $p/size)"; done
```

根分区的 `start` 必须是最大的那个；不是的话 growpart 扩不了，得先搬分区。

### 再改布局的话

改布局要搬数据，不是改个 `.nix` 就完事。oci 那次（`@` → 拆出 `@nix` + `@varlib`）
的脚本已经删了——它硬编码了 UUID，且 phase 4 的 `rsync --delete` 在迁移完成后源目录
已空，再跑一次会把 `@varlib` 里的服务状态全抹掉。要找它：提交 `zroqpkvk` 的父提交。

重写时要保留的四个要点：

1. **先 `nixos-rebuild boot`，再拷贝。** rebuild 会往还活着的老 `/nix` 写新 store 路径，
   拷贝必须发生在它之后，新一代才拿得到自己需要的东西。
2. **`cp -a --reflink=always`，源路径取子卷原位置**（`subvolid=5` 挂下的 `@/nix`），
   不走 `/nix/store` 那层 ro bind mount。`-a` 含 `--preserve=links`，
   `nix-store --optimise` 的硬链接保得住；reflink 让副本共享 extent。
3. **老数据先留着，分开一阶清理。** 新一代启不起来就在 GRUB 里选上一代——它的 stage-1
   不挂新子卷，会照常用 `@` 里的老副本。清理之后这条路就没了。
4. **清理时只能清空目录，不能删目录**（见下面那条坑）。

## 加一个包

先确定加在哪一层：

| 场景 | 文件 |
|---|---|
| 所有机器都要的 CLI 工具（git、htop、bat、yazi…） | `modules/home/cli.nix` |
| 两台 NixOS 都要的 btrfs 工具（btdu、xsz） | `modules/btrfs-tools.nix` |
| 仅 oci 用户需要的工具 | `hosts/oci/home.nix` |
| oci 服务器/btrfs 专用或须系统级的包 | `hosts/oci/packages.nix` |
| asahi 的 GUI 程序、字体 | `hosts/asahi/gui.nix` |
| asahi 的输入法相关 | `hosts/asahi/input.nix` |
| asahi 上与 macOS 双启动相关的工具 | `hosts/asahi/dualboot.nix` |
| macOS 的 GUI 应用、字体（nixpkgs 有的） | `hosts/darwin/configuration.nix` |
| macOS 特有的 CLI 工具 | `hosts/darwin/home.nix` |
| nixpkgs 没有/只能用 brew 的（cask、专有字体） | `hosts/darwin/configuration.nix` 的 homebrew 块 |

找包名：https://search.nixos.org 或 `nix search nixpkgs xxx`。

`steel` 在 aarch64 Linux 上保留禁用 JIT 的补丁，并单线程编译：Asahi 上多个
release/LTO 编译进程并行曾耗尽内存，导致 `rustc` 被 OOM killer 杀死。
并发限制仅作用于 steel，其余包仍按 Nix 的全局设置构建。

## 应用变更

两台 NixOS 机器的主机名都能对上 flake 里的 attribute（`asahi` 直接同名；oci 的真实
主机名 `instance-20260821-1942` 在 `flake.nix` 里做了别名），所以 `#target` 可以省略：

```bash
sudo nixos-rebuild switch --flake /etc/nixos          # 本机
```

macOS 侧（nix-darwin，主机名 XueMacBook-Pro 能对上 attribute，`#…` 可省）：
```bash
sudo darwin-rebuild switch --flake ~/.config/nix
```

switch 会顺带升级全部 homebrew 包，包括标了 `auto_updates` 的 cask（`greedyCasks`），
所以 Tailscale 等应用可能在 switch 途中被重装、短暂断线。

> 在 NixOS 上用 `sudo` 时 `~` 会展开成 `/root`，写绝对路径 `/etc/nixos`；
> macOS 的 sudo 保留用户的 `$HOME`，`~/.config/nix` 没问题。

也可以用 [nh](https://github.com/nix-community/nh)（`modules/home/cli.nix`，所有机器都装了）：
`NH_FLAKE` 已指向本机仓库，不用带路径，也不用自己加 sudo（需要时 nh 会自己提权），
切换前还会打出包版本 diff：

```bash
nh os switch        # NixOS（oci / asahi）
nh darwin switch    # macOS
```

macmini 本机没有仓库副本，没设 `NH_FLAKE`，照下面的远程推送方式来。

## Mac mini

Mac mini Mid 2011 Server（Macmini5,3，DMI 型号为准，不是 2012），无头，只走 ssh：
`ssh xerxes2@macmini.local`（avahi）。不在本机构建，从 x86_64 机器（cachyos）推：

```bash
nixos-rebuild switch --flake .#macmini --target-host xerxes2@macmini.local --sudo
```

本机构建的路径没有签名，远端会拒收（`lacks a signature by a trusted key`），
手动推时用 `nix copy --no-check-sigs --to ssh-ng://xerxes2@macmini.local <path>`。

这台机器的坑：
- **GRUB 黑屏**：Apple 固件上 GRUB 加载内核后一行字都没有，nomodeset 也没用。
  正式系统用 systemd-boot（EFI）没问题；装机 U 盘要在 rEFInd 里启动。
- **bcachefs**：6.18 起移出主线，是 nixpkgs 编的树外模块，所以内核跟 `linuxPackages`
  不追 latest。根是 SSD+机械盘两设备分层池，数据只一份，坏一块盘会丢数据。
  开机 dmesg 里的 `error reading superblock: EBUSY` 是 udev 规则重复上线设备，无害。
- **Wi‑Fi** 用自己补的 b43（[b43-ht](https://github.com/Xerxes-2/b43-ht)，flake input），
  主线 b43 在这块 BCM4331 上只有 2.4GHz。网卡名 `wlp3s0b1`。出问题开机选 "wl" 启动项回到
  闭源 `wl`（停维、nixpkgs 标 insecure，开机有 `Unpatched return thunk` 警告；升级内核时
  最容易编译失败，见 `hardware.nix` 的 TODO）。改补丁：在 b43-ht 仓库里改，
  从 x86_64 工作站运行 `bash -e scripts/flake-update.sh b43-ht` 更新后部署
  （`nix run .#update` 的 app 仅提供 aarch64）；本地试验可 `--override-input b43-ht path:...`。
- Wi‑Fi 密码不进仓库，在机器上 `nmtui` 配。
- **Wi‑Fi 固定在 2.4GHz**（2027-01，同样只存在机器上的 `DECO` 连接里，重装要重设）：
  现在的位置 5GHz 只有 −62 dBm，丢包 40–60%、上行几乎不通（6.18.55 和 6.18.71 都一样，
  不是升级退化），不固定的话约每 5 分钟在两个频段间来回切。2.4GHz 为 −40 dBm、不丢包。
  固定：`sudo nmcli c modify DECO 802-11-wireless.band bg`；挪近路由器后改成 `""` 恢复自动，
  改完 `sudo nmcli c up DECO` 生效。
- **只有 Wi‑Fi 时别在线 `switch` 大版本升级**：会先停 NetworkManager，断了可能连不回来。
  改用 `nixos-rebuild boot`（其余参数同上）再重启。
- **有线接局域网**：NetworkManager 的持久连接 `lan` 绑定 `enp2s0f0`，自动连接，
  IPv4 DHCP、IPv6 auto（原 `direct` 连接已改名，不再仅链路本地）。连接配置保存在机器上，
  换机时需重建；插路由器 LAN 口后可用 `ssh xerxes2@macmini.local`，或在路由器查 DHCP 地址。
  有线管理链路验证正常后，默认启动项已从 wl 改回 b43，wl 仍保留作回退。
  b43 的 EF/SSH 丢包已通过共享 BE 发送队列规避，HT40 保留；BCM4331 HT TX
  初始化通过 PCI API 请求 MRRS 512，避免 128 字节读请求造成的大量 TX FIFO 下溢。
  自适应聚合限长保留作平台受限时的兜底。已验证冷启动自动设置 512、重连、控制器
  重启，以及 10 分钟持续 TX（平均约 168 Mbps、无下溢）；系统休眠恢复尚未实测。
  所有 AC 使用 BE 硬件竞争，AP/mesh 在此模式下禁用；混合优先级满载延迟和拥塞
  扫描仍需复查，驱动调试应使用有线地址连接。
  迁到局域网后，下面按直连地址配置的 netconsole 不再保证可达，需另行更新目标地址。
- **ESP 只有 1 GB**，后面的 bcachefs 分区不能缩，扩不了。靠 initrd 瘦身（只留本机微码、
  bcachefs 模块去调试信息，62→34 MB）加 `configurationLimit = 5` 控制占用。
- **没有串口**：内核日志用 netconsole 经直连网线发到 cachyos 的 UDP 6666（地址写死在
  `configuration.nix`）。cachyos 上由用户服务 `macmini-netconsole` 存到
  `~/Dev/b43-re/netconsole.log`，防火墙要放行 `enp10s0` 的 udp 6666。oops 即 panic，
  10 秒后自动重启。
- 登录 shell 是 bash（几乎只被脚本 ssh 进来执行命令）。

## 在另一台机器上同步

改动推上去之后，到另一台机器：

```bash
cd /etc/nixos
jj git fetch
jj new main                                    # 或 jj edit main
sudo nixos-rebuild switch --flake /etc/nixos
```

**不要用 `git pull`**。它在 colocated 仓库里能跑，但绕过了 jj——jj 只能在下一条命令时
被动 import 并重置工作副本，属于让它替你兜底。

想先确认这次 switch 会动什么：

```bash
nix build --no-link --print-out-paths .#nixosConfigurations.oci.config.system.build.toplevel
nix store diff-closures /run/current-system <上面那个路径>
```

## 升级全部包

```bash
cd /etc/nixos
nix run .#update                      # 更新全部输入，并自动提交
nix run .#update -- nixpkgs-unstable  # 只更新指定输入
nix run .#update -- --dry-run         # 只看会生成什么提交信息
sudo nixos-rebuild switch --flake /etc/nixos
```

不要直接用 `nix flake update`：它一次动好几个输入，落成一个没有描述的
flake.lock 改动，事后看不出带进来什么。上面那个包装会把每个输入的 rev、
日期变化和 GitHub compare 链接写进提交信息。（已经手动改过 lock 的话，
`nix run .#update -- --commit-only` 可以补一个描述。）

更新后先求值再切，能提前抳掉选项重命名类的破坏：

```bash
nix eval --raw .#nixosConfigurations.asahi.config.system.build.toplevel.drvPath
```

asahi 的内核来自 `nixos-apple-silicon`，上游**没有 binary cache**（见其
`docs/binary-cache.md`），所以 nixpkgs 一动就要本地编内核，几十分钟起步。

## Asahi 桌面（Umbriel）

桌面使用 Umbriel + Noctalia，登录器默认选择 **Umbriel**。上游通过 `inputs.umbriel`
锁定，与宿主共用 nixpkgs；专用 `xdg-desktop-portal-umbriel` 提供屏幕共享。
Apple DCP 没有硬件 Gamma LUT。Umbriel 自带软件 Gamma 渲染器，但锁定的
`1bbbf155` 尚未设置协议的 fallback_gamma_size，也没把 SDR 表传给场景；
`software-gamma-wiring.patch` 补齐这两处连接，并保留 HDR 白点路径。
原来 niri 的整套着色器补丁已移除；Noctalia 仍按 4000K 设置夜灯。

配置在 `hosts/asahi/umbriel/config.nix`；缩放仍统一改 `display.nix`，刘海 bar 随之变化。
Noctalia 只写动态配色 `~/.config/umbriel/noctalia.toml`，主配置由 Home Manager 管理。
Noctalia 和 voxtype 通过 `graphical-session.target` 启动，X11 改用 Umbriel 内置的
按需 Xwayland，不再使用 xwayland-satellite。

保留原有 Super+T/D/S、H/J/K/L、工作区、媒体和亮度键；Super+Shift+/ 显示快捷键。
截图改由 Noctalia 执行：Super+Shift+3/4/5 分别截屏幕、区域、窗口，保存并复制；
3/5 加 Ctrl 只复制。区域截图使用 Noctalia 的确认界面。
Umbriel 没有对应的「扩展到剩余宽度」和「居中所有可见列」动作，原
Super+Ctrl+F/C 暂不绑定；Super+Ctrl+R 改为恢复整列高度。

**从 niri 首次迁移时使用 `boot`，不要在 niri 终端里执行 `nh os test/switch`。**
移除 niri.service 会停止整个图形会话，连运行部署的终端一起结束，导致激活中断；
登录器可能已经换成 Umbriel，但对应用户 unit 尚未安装，表现为 unit not found。
2026-11 的两次失败日志均显示执行 test 后一秒内 niri 与部署终端同时退出。

```bash
sudo nixos-rebuild boot --flake /etc/nixos#asahi
# 或 nh os boot；等命令完整成功退出，再保存工作并重启。
```

重启后在登录器进入 Umbriel。需要立即应用时，改在 Ctrl+Alt+F2 的 TTY 或 SSH 中
执行 switch，避免部署进程隶属正在被移除的图形会话。
进入后检查中文输入、锁屏、屏幕共享、截图和夜灯；夜灯需肉眼确认屏幕变暖。
配置可用 `umbriel config validate` 检查。2026-11 无头 GLES2 验证：原版拒绝
无 LUT 输出的 gamma-control；补丁版接受 2000K、启用软件色彩变换，客户端退出后恢复。
这不替代内屏变暖的目视检查。启动失败用 Ctrl+Alt+F2 进 TTY，
运行 `sudo nixos-rebuild switch --rollback` 后重新登录上一代桌面。

## Asahi Steam

Asahi Steam 使用原生 muvm/FEX，桌面应用菜单选择 **Steam**，或运行 `steam-native`。
已确认 Steam 启动及 Isaac 可玩；Fedora 容器和专用镜像已退役，旧
`~/Distrobox/steam` 数据保留。下载、更新和调试步骤见
[Steam 手册](hosts/asahi/steam/README.md)。Steam 客户端和游戏数据仍由用户管理。

## 更新 Asahi 固件

本机固件和设备校准数据在启动时由 initrd 从 ESP 的
`vendorfw/firmware.cpio` 加载，不再作为 flake 输入锁定或在构建时打包。
在 macOS 侧跑过 Asahi 安装器的 "Rebuild vendor firmware package" 后，
重启进入 NixOS 即会加载新固件，无需更新 flake.lock 或重新构建系统。
不要删除 ESP 上的 `vendorfw` 目录；迁移到此配置后需先构建、应用并重启一次。

AVD 硬解启用 VA-API，并设置 `hardware.asahi.avd.codecs = [ "all" ]`，
包含 H.264/HEVC；上游默认的 `all_free` 仅包含 AV1/VP9。AVD 固件由构建生成，
与 ESP 中的本机固件分开管理，改动 AVD 配置仍需重新构建并应用。

## 切回 macOS

启动盘的选择存在 NOR flash 的 NVRAM 里，`asahi-bless` 负责改它。包了一层：

```bash
boot-macos          # 只把「下次启动」设成 macOS，然后自己重启；终端里跑会问一句
boot-macos --now    # 设好之后立刻重启
```

**默认启动盘始终是 NixOS**（用的是 `--next`），所以从 macOS 重启回来自动就是 Linux，
不需要事后再 bless 一次。启动器里的 `Boot macOS Next` 是同一个脚本——它只打标记、不会
立刻重启，免得模糊搜索一回车就把没保存的东西弄丢。

想看/改默认启动盘用 `sudo asahi-bless -l`。

## 同步 macOS 的蓝牙配对和 Wi-Fi 密码

macOS 把蓝牙配对密钥和 Wi-Fi 密码也写在同一块 NVRAM 里，可以搬到 Linux 这边，省掉
每次切系统重新配对耳机、重输密码：

```bash
sudo asahi-btsync list && sudo asahi-btsync sync      # 蓝牙配对密钥 -> bluez
sudo asahi-wifisync list && sudo asahi-wifisync sync  # Wi-Fi 密码 -> NetworkManager
```

刻意没做成开机自动跑：配对不常变，而 `sync` 会改 `/var/lib/bluetooth` 并让 bluetoothd
重载配置。在 macOS 侧配好新设备之后手动跑一次就够了。

## 回滚

```bash
sudo nixos-rebuild switch --rollback    # 回到上一代系统配置
# 或在 jj 层面回退 flake.lock 后重建
```

注意 asahi 上 `boot.loader.systemd-boot.configurationLimit = 5`：ESP 只有 504M，
能回滚的代数就这么多，更早的已经从启动菜单里清掉了。

oci 上系统起不来时走 OCI 控制台的**串口控制台**，GRUB 菜单会出现在那里（保留 4 代，
`boot.loader.grub.configurationLimit = 4`）。这一点是靠 `modules/oci-guest.nix` 里的
`font = null`（连带 `splashImage = null`）换来的：NixOS 默认配了字体，grub.cfg 里就会有
`terminal_output gfxterm`，菜单只画在 VNC 那块虚拟显示器上，串口全程一片空白。

## 换新机器还原

```bash
sudo jj git clone --colocate https://github.com/Xerxes-2/nix.git /etc/nixos
sudo nixos-rebuild switch --flake /etc/nixos#<target>
```

（没有 jj 也可以直接 `git clone`，仓库对纯 git 是兼容的。）

asahi 还需要 `/boot/vendorfw/firmware.cpio` 存在（由 Asahi 安装器写入），
以及一份本机生成的 `hosts/asahi/hardware-configuration.nix`。

macOS 侧（先装 Determinate Nix 和 homebrew）：

```bash
jj git clone --colocate https://github.com/Xerxes-2/nix.git ~/.config/nix
sudo nix run nix-darwin/master#darwin-rebuild -- switch --flake ~/.config/nix
```

第一次 switch 之后 `darwin-rebuild` 就在 PATH 里了。

## 清理磁盘

```bash
nix store gc
```

两台 NixOS 机器都已开 `nix.gc.automatic` 和 `nix.optimise.automatic`（都是每周，
asahi 保留 30 天、oci 保留 14 天），正常不需要手动跑。

## 服务出问题时会推送到手机（ntfy）

`hosts/oci/services/ntfy.nix`：oci 上跑 ntfy 服务端，19 个关键单元挂了 `OnFailure=`，
失败时把 `systemctl status` 的尾巴推到 topic **`oci-alerts`**。

订阅（手机装 ntfy app，或浏览器开 https://ntfy.xerxes2.com）：

| 项 | 值 |
|---|---|
| 服务器 | `https://ntfy.xerxes2.com` |
| topic | `oci-alerts` |
| 账号 | `admin`，密码在 vaultwarden 里 |

服务器默认 `auth-default-access: deny-all`（公网可达，不能当公共中转），用户 / ACL /
令牌全部走 sops `ntfy-env` 声明式下发，**不要用 `ntfy user add` 改**——声明式条目每次
启动都会覆盖回来。发告警的是单独的 `alerts` 账号，对 `oci-alerts` 只有 write-only。

改覆盖范围：编辑 `ntfy.nix` 里的 `monitoredUnits` 列表。新加服务时记得回来加一行。

自测一条（`%n` 只在解析 unit 文件时展开，`systemd-run --property=` 走 D-Bus
不做 specifier 展开，所以这里必须把实例名写全）：

```bash
sudo systemd-run --unit=ntfy-selftest \
  --property=OnFailure=notify-failure@ntfy-selftest.service.service \
  /run/current-system/sw/bin/false
```

只想验证推送链路（令牌、网络）而不管 OnFailure 接线，可以直接跑通知器：

```bash
sudo systemctl start 'notify-failure@sshd.service.service'
```

**两个覆盖不到的盲区**：ntfy 自己挂了、整台机器失联——这两种情况没人能发出告警。
要补需要外部的 dead-man's switch（healthchecks.io 之类，或另一台机器上的 gatus）。

## 看服务器流量（vnstat）

`hosts/oci/services/vnstat.nix`，2027-01 启用，更早的历史没有：

```bash
vnstat -i enp0s6 -d   # 按日，保留 62 天
vnstat -i enp0s6 -m   # 按月，保留 25 个月
vnstat -i enp0s6 -l   # 实时速率
```

`enp0s6` 是公网网卡，`tailscale0` 单独记账；tailscale 的流量本来就从 `enp0s6` 出去，
两个数别相加。日 / 月按本机时区（墨尔本）切分。统计的是整机总量，分不出是哪个服务。

## 虚拟仓（chive paper）

`hosts/oci/services/chive.nix` + `hosts/oci/chive.toml`。跟着币安公开成交流跑一个模拟账本：
不下单、不签名、不读私钥，所以 sops 里没有它的东西。策略是 `breakout`（BTC/ETH 各 500）。

| 东西 | 位置 | 为何 |
|---|---|---|
| 账本（唯一真状态） | `/var/lib/chive/archive/*.toml` | 几 KB，每 60 秒原子重写；白拿 snapper 快照 + restic 异地 |
| aggTrades 缓存 | `/var/cache/chive`（经 `…/chive/aggtrades` symlink） | 数 GB 公开档案，可重下；不快照不备份，180 天按龄清理 |
| 配置 | git 里那份，每次启动覆盖到 `/var/lib/chive/chive.toml` | 直接改机器上那份会被覆盖 |

**首次启动要热身**：拉 56 天 aggTrades 建 Channel（6-8 GB CSV，压缩后少很多），
这段时间结构上不可能成交（种子期），几分钟后进 live。

**一两个月没任何成交是正常的**：这条规则六年回测里平均每 symbol 每年只开 3.5 笔、
在场率 34%。判断它活着看的是面板的 `Marked at` 时间而不是成交数：

```bash
journalctl -fu chive-paper                 # 日志（非 TTY 下面板降级为纯日志）
cat /var/lib/chive/archive/BTCUSDT.toml    # 账本本身就是给人读的：saved_at / 持仓 / Risk Line
```

**拒绝启动会叫醒你**：档案被改过、截断、版本与配置不符、两个 tenant 的段同时在场，
chive 会拒绝启动而不是静默重建一个空策略。`Restart=always` 配 5 次/小时的上限，
超过就进 failed → ntfy。升级（`nixos-rebuild switch`）无需手工步骤：
旧进程被杀与干净停止同义，新进程恢复账本、catch-up 自动补缺口。

**对账**（虚拟仓跑了一段时间之后）：同一个二进制已在 PATH 里。自己弄个工作目录：
Backtest 要往当前目录写 CSV，而 `/var/lib/chive` 是 chive 用户的。

```bash
mkdir -p ~/chive-check && cd ~/chive-check
ln -sfn /var/cache/chive aggtrades              # 复用服务已经下好的行情
cp /var/lib/chive/rules-snapshot.toml .         # Backtest 拒绝在没有它的情况下跑
chive backtest --strategy breakout \
  --symbol BTC/USDT --from <虚拟仓首日> --to <今天> --principal 500
```

## SillyTavern 的 Claude 订阅登录插件

**访问方式**：ST 只监听 `127.0.0.1:8000`（`listen: false`），经 cloudflared 隧道暴露
（dashboard 里的 public hostname → `http://localhost:8000`），隧道域名前面套 Cloudflare Access
只放自己 —— 和 lazycreep 同一套。所以 `sillytavern.yaml` 里 **`whitelistMode: false`**：
cloudflared 与 ST 同机，对端永远是 `127.0.0.1`，白名单在这里要么形同虚设（`whitelist.js`
只查对端的话全放行），要么变成负担（`enableForwardedWhitelist: true` 时要求对端和转发出的
客户端 IP **都**在表里，而出口 IP 是动态的）——这就是那句 `Connection from 127.0.0.1
(forwarded from …) has been blocked` 的来历。`basicAuthMode` 同样不用：它会把密码明文写进
这份进 git 的 yaml，而且只在 `listen: true` 时才装载（`server-main.js`）。

```bash
curl -sI https://<隧道域名>/ | head -1   # 期望 302 到 cloudflareaccess.com，而不是 ST 的 403
journalctl -u sillytavern | grep -i blocked   # 改完不该再有输出
```

`hosts/oci/services/sillytavern.nix`。服务端插件来自自己的仓库
[sillytavern-claude-oauth](https://github.com/Xerxes-2/sillytavern-claude-oauth)（flake input，
`flake = false`），在 nix 里用 pnpm 锁文件装好 node_modules 后整个进 store，
以 symlink 形式落在 `/var/lib/SillyTavern/plugins/claude-oauth`（这个目录 BindPaths 进
ST 只读的包目录 `plugins/`，和上游模块对 `extensions/` 的做法一样）。
`sillytavern.yaml` 里 `enableServerPlugins: true`、`enableServerPluginsAutoUpdate: false`。

界面扩展是同一个仓库，在 ST「扩展 → 安装扩展」里粘仓库地址装即可（走 ST 自己的
extensions 目录，不归 nix 管）。凭据落在 `/var/lib/SillyTavern/data/<用户>/claude-oauth/`。

**ubuntu 免 sudo 访问**：ubuntu 在 `sillytavern` 组里，`data/`、`extensions/`、`plugins/`
是 `2770`（setgid），服务 `UMask=0007`。ubuntu 手动放进去的文件默认只有组读，记得
`chmod g+w`，否则服务改不动。

```bash
journalctl -u sillytavern | grep claude-oauth   # 期望看到 Reverse proxy URL ... http://127.0.0.1:45277/v1
```

**更新插件**：`nix flake update sillytavern-claude-oauth` 再 switch。若上游的
`pnpm-lock.yaml` 变了，构建会报 pnpmDeps hash 不匹配：把 nix 里的 `hash` 置空，
rebuild，抄报错里的 `got:` 回去。

**保存聊天报「聊天完整性检查失败」**：不是聊天文件坏了，多半是有 U+2028/U+2029 混进了
聊天头（`chat_metadata` 里，比如 variables 存的一段提示词）。Node ≥24 的 readline 把这两个
Unicode 行分隔符也当换行，上游 `readFirstLine()` 借它读 JSONL 第一行，于是首行被截成半截
JSON，`checkChatIntegrity` 当文件损坏拒写。`services.sillytavern.package` 因此 override 成
带补丁的包（`hosts/oci/services/sillytavern-readfirstline.patch`，只按 LF 切行）。

```bash
journalctl -u sillytavern | grep -A1 'could not be parsed as a chat header'   # 确认是这条原因
```

**别照着弹窗输 OVERWRITE** —— 那是让你确认覆盖一个"读不出来"的文件，真点下去就用
客户端内存里的版本覆盖磁盘了。

## Battlesnake

`hosts/oci/services/battlesnake.nix`，代码在自己的仓库
[battlesnake](https://github.com/Xerxes-2/battlesnake)（flake input，提供包和 `services.battlesnake` 模块）。

> **当前已停用**（`services.battlesnake.enable = false`），把 CPU 让给 overtick 私服；
> 要复活改回 `true` 再 switch，并确认 Oracle VCN 的 TCP 8100 规则还在。

**Battlesnake 上填的 URL 是直连的 `http://152.67.123.41:8100`**，不是隧道域名：免费套餐的
Cloudflare 会把请求转到伦敦/阿姆斯特丹等远处机房再进悉尼隧道，实测比直连慢 4–6 倍，
500ms 超时根本不够（原因和数据见 `battlesnake.nix` 注释）。直连需要两处放行 TCP 8100：
NixOS 防火墙（模块 `openFirewall`，已声明）和 **Oracle 控制台 VCN 的 security list**（手动）。

隧道 `https://snake.xerxes2.com`（→ `http://localhost:8100`，不套 Access）只留给自己调试。

```bash
curl -s http://152.67.123.41:8100/            # 期望返回 {"apiversion":"1",...}
sudo journalctl -u battlesnake -f             # 每回合一行 move ... (x ms)；DynamicUser 的日志普通用户读不到
```

**更新蛇**：在蛇仓库推送后 `nix flake update battlesnake` 再 switch。

**天梯 A/B**：程序自带按 game id 首位奇偶分组的对照（`start` 日志里 `arm=legacy/new`），
用来在同一批对手上比较新旧配置（现在比的是新旧 Standard 权重）；`SNAKE_AB=0` 关闭。

## Screeps 私服（overtick）

`hosts/oci/services/overtick.nix`，用同一个 [overtick](https://github.com/Xerxes-2/overtick)
flake input 提供的包和 `services.overtick` 模块。上游文档明确说连接不加密、谁连得上谁就能注册，
所以**只给 tailnet 里的朋友玩**，不走 cloudflared、不开公网防火墙；`openFirewall = true` 会
放行所有网卡，故意不用。

**Tailscale 进 tailnet**：主机 `services.tailscale` 早就 enable 但一直没登录，首次手动 enroll：

```bash
sudo tailscale up --hostname=oci    # 按提示打开登录链接；prefs 存在 /var/lib/tailscale，重启不掉
tailscale ip -4                     # 给朋友的地址，端口 21025
```

别把朋友拉进整条 tailnet（`oci-rex` 等节点会一起暴露）：在 Tailscale 控制台把 **oci 单个节点**
Share 给他们即可，他们装 Tailscale 客户端连上后，在 Steam 的 Screeps 里把 `100.x.y.z` 填成私服
地址、端口 `21025`、服务器密码留空，首次进游戏起用户名、选房放 spawn。防火墙只放行
`tailscale0` 的 21025（`hosts/oci/services/overtick.nix`），公网网卡不通。

**Steam Web API key** 在 sops 的 `steam-key`，内容必须是 `STEAM_KEY=...` 一行（environmentFile
格式），首次部署时是占位值 `STEAM_KEY=REPLACE_ME`：

```bash
# key 从 https://steamcommunity.com/dev/apikey 申请
read -s KEY           # 粘贴 key 后回车（不进 shell 历史）
nix shell nixpkgs#sops -c sops set /etc/nixos/secrets/oci.yaml '["steam-key"]' "\"STEAM_KEY=$KEY\""
sudo systemctl restart overtick
sudo journalctl -u overtick -n 5        # 第一行必须出现 steam=true，steam=false 说明没拿到 key
```

| 东西 | 位置 | 为何 |
|---|---|---|
| 世界存档 | `/var/lib/private/overtick/world.redb`（`/var/lib/overtick` 是 systemd 的 symlink） | DynamicUser 的 StateDirectory，在 `@varlib` 里随小时快照走 |
| 备份 | `/var/backup/overtick/world.redb` ← 每日 02:40 的 `backup-overtick` | 走 0.2.0 的 `overtick admin backup`，服务不停；restic 03:00 收走；失败进 ntfy |
| Steam key | sops `steam-key` → `/run/secrets/steam-key` | 直接做 systemd EnvironmentFile |
| 端口 | `0.0.0.0:21025`，但防火墙只放行 `tailscale0` | tailnet IP 动态，bind 只能写 0.0.0.0，真正的门是接口规则 |

**运行时管理**：0.2.0 起 `overtick admin` 通过 `<db>.admin/socket` 跟运行中的服务对话，不用停服
（socket 属于 DynamicUser，sudo 才连得上）。常用子命令：`status`、`players`、`token NAME`、
`revoke NAME [PREFIX]`、`pause`/`resume`、`tick-ms N`、`registration open|closed`、`respawn NAME`、
`backup FILE`。命令行的 pause / tick-ms / registration 只持续到下次重启，重启后看 serve 的 flag。

```fish
sudo overtick admin --db /var/lib/overtick/world.redb status
sudo overtick admin --db /var/lib/overtick/world.redb players
```

**给玩家发 token**（上传代码用；永久有效，0.2.0 起可以 `revoke`，照旧私发）。对方要先登录过一次
并起好用户名：

```fish
sudo overtick admin --db /var/lib/overtick/world.redb token PLAYER_NAME
# 泄露就吊销：单个 token 用前缀，或 revoke NAME 清掉他全部 token 和密码
sudo overtick admin --db /var/lib/overtick/world.redb revoke PLAYER_NAME PREFIX
```

**当前世界设置**（`hosts/oci/services/overtick.nix` 的 `settings`，⚠️ 写 `settings` 会整体替换
模块默认的 `sector = true` / `director = true` / `tick-ms = 1000`，所以默认项都照抄）：

| 项 | 值 | 说明 |
|---|---|---|
| `sectors` | `"4x4"` | 16 个 sector 网格（每个 10x10 房间，跨区之间加连接带 → `4*10+1` = 41x41 = 1681 房间、16 个 center）。不写 `sectors` 而写 `--sector` 是单个 sector 100 房间。**地图 flag 只对新世界生效**：改这里（或 `seed`）必须先停服删掉旧 `world.redb`，否则沿用旧世界 |
| `director` | `true` | 开 NPC 入侵事件 |
| `season12` | `true` | 赛季 12 规则（0.2.16 起对已有世界也补 highway keeper lair） |
| `tick-ms` | `500` | 2 tick/s（官方 1000ms；实测引擎 ~20ms/tick，一半预算仍很富余） |
| `wasm-only` | 不设 | 未开：raw `.wasm` 和 JS bot 都能上传，console 与 Memory 编辑可用（0.2.11 起 JS bot 各自独立进程，有 CPU/内存上限）。开了就只跑 raw `.wasm`，拒 JS 上传和 console 命令 |
| `cpu-limit` | `100` | 每个玩家每 tick 的 `Game.cpu.limit`（官方 20，私服放宽到 100） |
| `start-at` | （已删） | 0.2.29 起只对**新世界**生效并存入数据库，重启改参数不再影响已有世界；新世界开局用 `admin new-world --start-at ...`，已有世界用 `admin pause` |
| `history-dir` | `/var/lib/overtick/history` | 房间回放全部落盘（默认只在内存留 64MiB，重启丢）。4x4 图 20 活跃房间 1 tick/s 约 1GB/天，剩 <1GiB 时停写；`backup` 不复制它 |

**朋友都注册完后锁服**：先 `registration closed` 立刻生效，再把 `closed-registration = true;`
加进同一个 `settings` 块（重启后生效；别只加这一行把默认项冲掉），否则重启后又开放注册。

**统一开局时间**：0.2.29 起用 `sudo overtick admin --db /var/lib/overtick/world.redb new-world --start-at 2026-12-31T20:00+11:00`（必须带 UTC 偏移；可顺便带 `--sectors`）；对已在跑的世界想停住用 `admin pause` 或启动参数 `--paused`。
过了这个时间再重启不会回溯，世界按真实时间继续跑；要再改期就改这里。开局前玩家可以先登录、
放 spawn、传代码。

**更新**：flake input 钉在 tag（见 `flake.nix` 注释），换版 = 改那一行的 tag 再
`nix flake update overtick` 再 switch。升级前先备份（`/var/backup/overtick/world.redb`，或
`sudo overtick admin --db /var/lib/overtick/world.redb backup FILE`）；停服重启就会保存世界。
玩家上传的 raw `.wasm` 可能要用同一版 overtick 重新编译。

## 黑匣子（overtick-blackbox）

`hosts/oci/services/overtick-blackbox.nix`，代码在自己的仓库
[overtick](https://github.com/Xerxes-2/overtick)（flake input，提供包和
`services.overtick-blackbox` 模块）。24/7 连 Screeps 季节服（`https://screeps.com/season`
的 `shardSeason`），把 bot 通过 sink 房间 RoomVisual 发出的 wire 帧收下来，存成
WAL + ZSTD Parquet。

**sink 房间** `W0N0` 必须与 bot 的 `declarations.blackbox.room` 一致；bot 不开 blackbox
或不往这个房间写帧，采集器连上了也只会空跑。

**token** 在 sops 的 `screeps-token`（季节服 API token），首次部署时还是占位值：

```bash
read -rs TOKEN        # 粘贴 token 后回车（不进 shell 历史）
nix shell nixpkgs#sops -c sops set /etc/nixos/secrets/oci.yaml '["screeps-token"]' "\"$TOKEN\""
sudo systemctl restart overtick-blackbox
```

| 东西 | 位置 | 为何 |
|---|---|---|
| WAL + Parquet | `/var/cache/overtick-blackbox` | 7 天 / 2GiB 滚动调试档案：放 `@cache`，不快照不备份 |
| token | sops `screeps-token` → `/run/secrets/screeps-token` | LoadCredential；DynamicUser 只从 credential 目录读取 |
| 只读 HTTP | `127.0.0.1:9140`（`/health` `/index` `/slice` `/terrain/{room}`） | 没鉴权，只绑回环；本机 `curl` 或 SSH 隧道 |

```bash
sudo journalctl -u overtick-blackbox -f    # 期望出现 connected to … (room:shardSeason/W0N0)
sudo ls /var/cache/overtick-blackbox       # WAL 与 flush 出来的 parquet
curl http://127.0.0.1:9140/health          # {"ok":true,"ticks":…,"segments":…}
```

**更新**：flake input 钉在 tag（见 `flake.nix` 注释），换版 = 改那一行的 tag 再
`nix flake update overtick` 再 switch。查询/回放用同一个仓库的二进制
（`overtick-blackbox query --data-dir /var/cache/overtick-blackbox …`，要 sudo 才能读
DynamicUser 的目录）。

## Rex

oci 上的 Rex 是 ubuntu 的 personal server：Home Manager 模块 `services.rex`（`hosts/oci/home.nix`），
跑在 user service `rex` 里，靠 ubuntu 的 linger 开机拉起、退出登录不停。远程除了公网 ssh，
还开了内置 Tailscale（节点名 `oci-rex`，见 `home.nix` 注释），不用 NixOS 模块的 login server。
首次启动要在 `journalctl --user -u rex` 里点登录链接完成 enroll（tailnet 需开 MagicDNS + HTTPS），
之后客户端连 `rex --server oci-rex.<tailnet>.ts.net ls`。

```bash
rex server status                 # 服务跑着没
systemctl --user start rex        # rex server stop 之后 systemd 不会自动拉起，用这个
journalctl --user -u rex          # 日志
```

**更新**：`nix flake update rex` 再 switch。`rex.service` 是 `X-SwitchMethod=keep-old`，
switch 不会重启它；想用上新版要手动 `systemctl --user restart rex`，
**这会结束所有会话**。

HM 接管了 `~/.ssh/config`，里面只有 Rex 的 ssh guard（从 rex 终端 ssh 出去时不把
`TERM=xterm-rex` 带过去）。要加 ssh 配置就写 `programs.ssh`，别直接改那个文件。

## 已知的坑

**JACK 客户端用 `pw-jack <程序>` 启动。** 不再启用已弃用的
`services.pipewire.jack.enable`，避免它向整个桌面注入 `LD_LIBRARY_PATH`；
`pipewire.jack` 已安装，常规 ALSA / PulseAudio 音频仍由 PipeWire 接管。

**DRM 流媒体（Netflix / Spotify Web / Prime）需要 Widevine，Mozilla 不给 aarch64 出。**
`gui.nix` 里按 Asahi 上游的办法自己装了一份（从 ChromeOS 镜像里取 arm64 CDM 再改 ELF），
Zen 和 Firefox 都配好了。它是 unfree 且不可再分发的，所以在 `modules/unfree.nix` 里单独放行。
播不出来时先看 `about:support` 里 `media.gmp-widevinecdm` 有没有加载。

**USB-C 外接显示器（DP alt mode）在稳定内核上没有**，要自己编 `fairydust` 分支。HDMI
可用。

**OCI 控制台的实例指标（CPU / 内存 / 磁盘 / 网络）必须靠 agent 主动上报，不装就是空的。**
nixpkgs 没有这个包，`services/oracle-cloud-agent.nix` 从 Oracle 的 arm64 snap 里解出
静态 Go 二进制自己封装，只启用 `gomon` 一个插件。版本是手动 pin 的，升级办法见该文件
里的 `TODO revisit`。启动后要等约 50 秒才有第一次上报：这台机器是 IPv4 单栈，而 OCI
SDK 每次都先撞一遍 IPv6 元数据端点（`fd00:c1::a9fe:a9fe` 返回 404）才回退，属正常。

**别开 Custom Logs Monitoring 插件。** 它装的 `unified-monitoring-agent` 是 Oracle 打包的
Fluentd：一整套 embedded Ruby + 136 个 gem、318 MB，unit 里写着 `MemoryMax=5G`。Ubuntu
时代它在这台机器上空转吃掉几百 MB 内存（控制台侧没配日志采集，`fluentd.conf` 是 0 字节）。
`oracle-cloud-agent.nix` 的 `agent.yml` 里根本不声明它，二进制也不进 store。

**Cloud Guard Workload Protection 插件同理。** 拆开看过：snap 里的 `oci-wlp` 只是个安装
器（带着 Oracle 的 deb GPG key，二进制里就是 `apt-get -y install` / `yum -y install`），每
60 分钟醒一次去拉 `wlp-agent` 包，那个包内部跑 osqueryd。NixOS 上没 apt/dpkg/rpm，
永远装不上。

**插件的期望状态改不进 flake。** 它存在实例的 `agentConfig` 里，是 OCI 的资源属性，
只能在控制台（实例 → Oracle Cloud Agent 标签页）或 API 侧改。**重装机器后记得重新把
Custom Logs Monitoring 和 Cloud Guard Workload Protection 取消勾选**，否则那两项一直
是 Invalid，agent 每轮健康检查都为它们白跑一次重试，还会掩盖真正的故障。当前那一
页应该只剩 `Compute Instance Monitoring: Running`。

查当前期望状态（不用开控制台）：

```bash
curl -sH 'Authorization: Bearer Oracle' http://169.254.169.254/opc/v2/instance/ \
  | grep -E '"name"|desiredState'
```

**合盖休眠每小时掉 2-3% 电**，是 s2idle 的已知状态（AsahiLinux/linux#262），配置层面
无解。

**真彩（24-bit）跨 SSH 得两端配，终端自己说了不算。** 终端把自己支持真彩这件事写在
`COLORTERM` 里，而 ssh 默认只带走 `TERM`（走 pty-req，不受 `AcceptEnv` 管），sshd 又
默认拒收任何客户端环境变量 —— 于是对面只剩 `TERM=xterm-kitty`，而 pi 的能力探测偏偏
不看 TERM 认 kitty（只认 `COLORTERM` / `KITTY_WINDOW_ID` / `TERM_PROGRAM`），就把会话
判成 256 色。`hosts/oci/services/misc.nix` 已经放行，**客户端还得 SendEnv**：

```sshconfig
Host *
  SendEnv COLORTERM
```

仓库管的客户端都打开了：macOS 侧在 `hosts/darwin/home.nix` 的 programs.ssh 里，
asahi 在 `hosts/asahi/configuration.nix`（系统级 `ssh_config`，不动没进仓库的
`~/.ssh/config`）。跑 kitty 的 cachyos 不归仓库管，连 `oci` 前自己补上。验证：
`PI_TUI_WRITE_LOG=/tmp/pi.log pi` 之后看日志里有没有 `38;2;`（真彩是 `38;2;r;g;b`，
256 色是 `38;5;n`）——一个都没有就是没生效，`PI_TRUE_COLOR=1` 可临时盖上。

**新文件必须先让 jj 快照到，否则 nix 看不见**（报 `Path '...' is not tracked by
Git`）。跑一条 `jj st` 即可，原理见 `AGENTS.md`。

**oci 那块独立的 ext4 /boot（sda16，923M）是 Ubuntu 云镜像的遗留，下次装机别沿用。**
OCI 的 Ubuntu 镜像自带「98M ESP + ext4 /boot + 根」三分区，oci 是在它上面装的 NixOS，
于是 ESP 太小 → 只能用 GRUB → 内核拷进 /boot → /boot 一满就得卡 `configurationLimit`。
事后想把 sda16 并回根分区不划算：它夹在 ESP 和根分区中间，根分区起点前移等于把整个
btrfs 往前搬一遍（btrfs 记的是相对设备起点的物理偏移），为 0.6% 的空间不值得，就这样留着。
下次（nixos-anywhere / disko）整盘重分区，只要两个分区：

- ESP（vfat，几十到 100M）：只放 GRUB 自己的 `EFI/BOOT/BOOTAA64.EFI`；
- 其余整块 btrfs：/boot 就是 `@` 里的普通目录（或单独一个 `@boot` 子卷）。

这能成立的前提：GRUB ≥ 2.04 才读得了 zstd 压缩；NixOS 的 `install-grub.pl` 会用
`btrfs subvol show` 把子卷路径算进 grub.cfg，`/nix` 在 `@nix` 里也找得到；
`boot.loader.grub.copyKernels` 保持默认 false，/boot 和 store 同在一个 fs 时 GRUB
直接从 store 读内核，/boot 里只剩 grub.cfg，不会再满。代价：btrfs 上 GRUB 写不了
grubenv（`default = "saved"` 之类不能用）；要加密 /boot 的话 GRUB 只稳定支持 LUKS1
或 PBKDF2 的 LUKS2，不支持 argon2。

**btrfs 的压缩挂载选项是整个文件系统的属性，不是子卷的。** 同一个设备上所有挂载
点的 `compress-force=` 必须写成一样，否则实际生效的是最后挂上的那份。两台机器都用
`btrfsOpts` / 共享列表来保证这一点。

**改了挂载选项要重启才生效。** `nixos-rebuild switch` 不会重挂已挂载的文件系统；
压缩也只对之后写入的数据生效。

**从 `subvolid=5` 下删东西时，删不掉充当挂载点的那个目录。** 比如把顶层挂在
`/mnt/top` 后，`rm -rf /mnt/top/@/nix` 会报 `Device or resource busy`，尽管
`mountpoint /mnt/top/@/nix` 说它不是挂载点。因为 btrfs 整个 fs 共用一个 superblock、
各子卷挂载共享 dcache，这个路径和 `/` 上被 `/nix` 盖住的目录是同一个 dentry，
而内核判 EBUSY 看 dentry 不看路径。内容删得掉，目录本身删不掉——也不应该删，
没它 `/nix` 没地方挂。用 `find <dir> -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +`。

## 复查清单（TODO）

所有绕开上游 bug 的补丁、以及跟着上游版本会失效的假设，都在原地留了统一格式的
`TODO revisit:` 注释（格式约定见 `AGENTS.md`）。列出来：

```bash
rg -n --glob '!flake.lock' 'TODO revisit' /etc/nixos
```

升级 `nixpkgs` / 内核 / noctalia 之后按这份清单走一遍，能删的就删掉，删不掉的把
`last:` 那行的日期和结论更新掉。**源码核对、求值、dry-run 不等于构建或运行验证**；
复查时分别记下 flake 锁定版本和机器实际运行版本，没做的测试明确标待验证。

## 迁移历史

从 Ubuntu 26.04 经 NIXOS_LUSTRATE 原地迁移、三个 rootless 容器迁为原生服务的记录，
都在提交历史里：`jj log`。
