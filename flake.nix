{
  description = "多机 Nix 配置：NixOS 服务器 + 其他装有 Nix 的机器";

  inputs = {
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    nixos-apple-silicon = {
      url = "github:nix-community/nixos-apple-silicon";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # 原生 muvm/FEX Steam 试用入口；与宿主共用 Mesa/FEX 版本，避免另一套 nixpkgs 漂移。
    nixos-muvm-steam = {
      url = "github:dramforever/nixos-muvm-steam";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # Umbriel 上游自带软件 Gamma 回退和专用屏幕共享 portal，替代本地 niri 补丁。
    umbriel = {
      url = "github:noctalia-dev/umbriel";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
      inputs.home-manager.follows = "home-manager";
    };
    # Mac mini 的 BCM4331 用的 b43 补丁（5GHz、11n）；见 hosts/macmini/hardware.nix。
    b43-ht = {
      url = "github:Xerxes-2/b43-ht";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    determinate = {
      url = "https://flakehub.com/f/DeterminateSystems/determinate/3";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # btrfs 实际占用核算（压缩 / reflink / 部分覆盖的 extent 都算进去），
    # 不在 nixpkgs 里。两台 NixOS 机器都用，见 modules/btrfs-tools.nix。
    xsz = {
      url = "github:SaltyKitkat/xsz";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # 自己的交易盒子，oci 上跑 `chive paper` 做虚拟仓验证。它的 flake 只出包、
    # 不出服务模块：哪个子卷放不可再生的 Archive、哪个放可重下的行情缓存，
    # 是本机的事，写在 hosts/oci/services/chive.nix。
    # 钉在 tag 而不是默认分支：flake.lock 本来就按住了 rev，但 flake-update
    # 不带参数时会把所有输入抬到各自分支的头 —— 那会把虚拟仓的二进制
    # 顺手换成上游此刻正在写的任何东西。tag 不动，所以 update 对它是空操作，
    # 换版变成改这一行的一次有意识的提交（并接受那次重编）。
    chive = {
      url = "github:Xerxes-2/chive-rs/paper-v1";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # SillyTavern 的 Claude 订阅登录插件（自己的仓库，不是 flake，只当源码用）。
    # 打包和挂载在 hosts/oci/services/sillytavern.nix。更新它就是 flake update
    # 这一个输入；插件零运行时依赖（OAuth 流程打包在 vendor/），不用管 node_modules。
    # 自己的 Screeps 客户端（Gateway + 前端），oci 上跑，见 hosts/oci/services/lazycreep.nix。
    # 有意不 follows nixpkgs：前端的 pnpm 依赖按固定输出哈希锁定，哈希跟着它自己锁的 nixpkgs
    # （pnpm 版本）走；换成这里的 nixpkgs，pnpm 一变哈希就对不上、构建失败。代价是多一份 nixpkgs 源码。
    lazycreep.url = "github:Xerxes-2/lazycreep";
    # 自己的 Battlesnake 蛇（F#），oci 上跑，见 hosts/oci/services/battlesnake.nix。
    # 可以 follows：没有锁哈希的外部依赖（nix/deps.json 为空，FSharp.Core 随 SDK 自带），
    # 换 nixpkgs 只是换 .NET 10 的补丁版本。更新蛇 = nix flake update battlesnake 再 switch。
    battlesnake = {
      url = "github:Xerxes-2/battlesnake";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # 自己的 Screeps 引擎 + 私服 + 24/7 wire 黑匣子采集器，oci 上跑，见
    # hosts/oci/services/overtick.nix 和 overtick-blackbox.nix。构建输入锁在
    # Cargo.lock + rust-toolchain.toml，所以 follows 没问题。钉在 tag：不带参数的
    # flake update 不该把引擎/私服顺手换成上游此刻的任意提交（raw .wasm bot
    # 要跟引擎版本对齐），换版 = 改这一行再 nix flake update overtick 再 switch。
    overtick = {
      url = "github:Xerxes-2/overtick/v0.2.24";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # Rex 终端复用器，oci 上作为 ubuntu 的 personal server 跑（见 hosts/oci/home.nix）。
    # 上游有 stable / preview / snapshot 三个 channel，用 stable（2026-11 时还 404，
    # 后来恢复，已从 snapshot 切回 stable）。URL 总指向最新版，
    # flake.lock 钉住具体版本，升级 = nix flake update rex。
    # 包是预编译二进制，nixpkgs 只用于打包包装，follows 省一份 nixpkgs。
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/stable.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    sillytavern-claude-oauth = {
      url = "github:Xerxes-2/sillytavern-claude-oauth";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs-unstable,
      home-manager,
      sops-nix,
      nix-darwin,
      determinate,
      ...
    }@inputs:
    let
      system = "aarch64-linux";
    in
    {

      # `nix run /etc/nixos#update` —— 更新 flake.lock 并自动把"更新了什么"写进提交
      # 信息。两台 NixOS 机器和 macOS 侧都可能跑，所以两个平台都给。
      apps = nixpkgs-unstable.lib.genAttrs [ "aarch64-linux" "aarch64-darwin" ] (
        sys:
        let
          pkgs = nixpkgs-unstable.legacyPackages.${sys};
        in
        {
          update = {
            type = "app";
            program = pkgs.lib.getExe (
              pkgs.writeShellApplication {
                name = "flake-update";
                # jq 解析 lock，jujutsu 提交，coreutils 保证 macOS 上也是 GNU date
                runtimeInputs = with pkgs; [
                  coreutils
                  jq
                  jujutsu
                ];
                text = builtins.readFile ./scripts/flake-update.sh;
              }
            );
          };
        }
      );

      nixosConfigurations.oci = nixpkgs-unstable.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          home-manager.nixosModules.home-manager
          sops-nix.nixosModules.sops
          ./modules/unfree.nix
          ./hosts/oci/configuration.nix
          ./hosts/oci/home.nix
        ];
      };

      # 主机名别名：本机上 `nixos-rebuild switch --flake ~/nixcfg` 可省略 #oci
      nixosConfigurations."instance-20260821-1942" = self.nixosConfigurations.oci;

      nixosConfigurations.asahi = nixpkgs-unstable.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          home-manager.nixosModules.home-manager
          ./modules/unfree.nix
          inputs.umbriel.nixosModules.default
          ./hosts/asahi/configuration.nix
          ./hosts/asahi/home.nix
        ];
      };

      # Mac mini Mid 2011 Server（x86_64）：家里的无头折腾机，bcachefs 分层池。
      nixosConfigurations.macmini = nixpkgs-unstable.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          home-manager.nixosModules.home-manager
          inputs.b43-ht.nixosModules.default
          ./modules/unfree.nix
          ./hosts/macmini/configuration.nix
          ./hosts/macmini/home.nix
        ];
      };

      # MacBook（Apple Silicon，Determinate Nix）：macOS 侧，nix-darwin 接管，
      # Home Manager 作为其模块运行（曾是 standalone home-manager 入口）。
      # 使用：sudo darwin-rebuild switch --flake ~/.config/nix
      darwinConfigurations."XueMacBook-Pro" = nix-darwin.lib.darwinSystem {
        system = "aarch64-darwin";
        specialArgs = { inherit self; };
        modules = [
          determinate.darwinModules.default
          home-manager.darwinModules.home-manager
          ./modules/unfree.nix
          ./hosts/darwin/configuration.nix
          ./hosts/darwin/home.nix
        ];
      };
    };
}
