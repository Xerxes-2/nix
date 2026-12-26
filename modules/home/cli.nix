# 跨机器共享的 CLI 工具集（Home Manager 模块，Linux/macOS 通用）。
# 各 host 的 home.nix 导入此模块，平台特有工具在各自 host 里追加。
{ lib, pkgs, ... }:
let
  # steel 0.8.3 turns its cranelift JIT on by default, and on aarch64-linux the
  # JIT code corrupts memory: `steel install.scm` in postInstall segfaults
  # (exit 139), and Hydra fails the same drv (build 351596897). The bug is
  # https://github.com/mattwparas/steel/issues/722, and STEEL_JIT=false is
  # confirmed to work around it. Upstream already compiles the JIT out on
  # windows-aarch64, so we add linux to that cfg. That fixes the build and
  # runtime together without a wrapper env var. aarch64-darwin is unaffected
  # and keeps the cached original.
  # TODO revisit: on every steel bump
  #   check: steel#722 is closed / Hydra steel.aarch64-linux builds green
  #   then:  drop this override and use pkgs.steel directly
  #   last:  2026-12, steel 0.8.3, #722 open
  steel =
    if pkgs.stdenv.hostPlatform.isLinux && pkgs.stdenv.hostPlatform.isAarch64 then
      pkgs.steel.overrideAttrs (old: {
        # Asahi 上多个 release/LTO rustc 并行曾两次触发全局 OOM（2026-11）。
        # 只限制这个包，避免整机 rebuild 都被迫串行。
        preBuild = (old.preBuild or "") + ''
          export NIX_BUILD_CORES=1
        '';
        postPatch = (old.postPatch or "") + ''
          substituteInPlace crates/steel-core/src/steel_vm/vm.rs crates/steel-core/src/steel_vm/vm/jit.rs \
            --replace-fail 'all(target_os = "windows", target_arch = "aarch64")' \
                           'all(any(target_os = "windows", target_os = "linux"), target_arch = "aarch64")'
        '';
      })
    else
      pkgs.steel;

  # unar 在 Linux 上依赖 gnustep-base 1.29.0，clang 21 让它构建炸掉：
  # configure 里 -fconstant-string-class 的测试用 `FooConstantString *` 接
  # `NSString *` 字面量，clang 把 -Wincompatible-pointer-types 默认当成了
  # 错误；过了这关，NSBackgroundActivityScheduler.h 又把 `__block` 放
  # 实例变量上，clang 21 直接拒绝。上游 nixpkgs 已用这两条 gnustep 上游
  # 补丁修好（PR #607236，2026-12-25），但 nixos-unstable 频道还没跟进，
  # 先本地带上。darwin 的 unar 不用 gnustep-base，不受影响。
  # TODO revisit: nixos-unstable 过了 2026-12-25 的 gnustep-base 修复后
  #   check: 删掉这个 override 后 `nixos-rebuild build` 里 unar 仍能出缓存/构建成功
  #   then:  删掉 gnustep-base / unar 这两个绑定，packages 里换回 pkgs.unar
  #   last:  2026-12, nixpkgs cdaea04（clang 21.1.8），PR #607236 未进 nixos-unstable
  gnustep-base = pkgs.gnustep-base.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      # https://github.com/gnustep/libs-base/issues/589
      (pkgs.fetchpatch {
        url = "https://github.com/gnustep/libs-base/commit/bace6f54fd5fb882cb3adc79c87cc82d5c6d9c70.patch";
        hash = "sha256-+dYOpMulyB2A4O2yILrE0EhrerEmhmN1jY4xwgdxcYo=";
      })
      # https://github.com/gnustep/libs-base/issues/809
      (pkgs.fetchpatch {
        url = "https://github.com/gnustep/libs-base/commit/4a61eee44f537e5f83f68d447c29a6e5b6e40fdc.patch";
        hash = "sha256-f3v4JxHnUnIoyfecXx4B051OKyWXLLpHrUZbP9N4WYI=";
      })
    ];
  });
  unar = pkgs.unar.override { inherit gnustep-base; };
in
{
  # nh：nixos-rebuild / darwin-rebuild 的前端，自带 nvd 式的版本 diff 和构建树。
  # flake 写进 NH_FLAKE，`nh os switch` / `nh darwin switch` 不用再带路径；
  # 仓库在 NixOS 上的位置是 /etc/nixos，darwin 在 hosts/darwin/home.nix 覆盖。
  # 只用它做 rebuild：nh.clean 不开，定期 GC 仍由各系统的 nix.gc 负责
  # （NixOS 的 programs.nh.clean 与 nix.gc.automatic 互斥，没必要换）。
  programs.nh = {
    enable = true;
    flake = lib.mkDefault "/etc/nixos";
  };

  # 登录 shell。真正把 fish 设为登录 shell 的是各系统层的
  # `programs.fish.enable`（NixOS 上还有 `users.users.<u>.shell`；darwin 上
  # nix-darwin 的同名选项负责写 /etc/shells 和 vendor 补全）。
  #
  # 这里开的是 HM 模块，管 ~/.config/fish/config.fish，让 HM 装的包和
  # home.sessionVariables 在 fish 里也生效。
  programs.fish.enable = true;

  # 有几样自己交互时基本不碰，但编码 agent 会顺手就用（一没有就退化成
  # 手写一堆 shell 或者干脆放弃）：python3 / jq / yq-go 处理数据，file、dig、
  # socat 排查，nvd / nix-diff / nurl 专门伺候这个仓库的日常。
  home.packages = with pkgs; [
    bat
    btop
    claude-code
    codex
    curl
    difftastic
    dnsutils # dig / nslookup / nsupdate
    eza
    fastfetch
    fd
    file
    gh
    git
    go
    htop
    jjui
    jq
    jujutsu
    lnav
    nano
    nixd
    nix-diff # 两个 drv 到底差在哪（rebuild 结果不符预期时）
    nixfmt
    nix-index
    nodejs
    nurl # 加新包时自动出 fetcher + hash，省掉手抄 sha256
    nvd # rebuild 前后的包版本 diff
    osv-scanner
    pi-coding-agent
    pnpm
    powershell
    procs
    # 不含 pip/setuptools（nixpkgs 把 ensurepip 打断了），只是个能跑
    # 脚本的完整 stdlib；要临时装第三方库用 uv。
    python3
    ripgrep
    rsync
    sd
    socat
    sqlite
    steel # let 里的版本：aarch64-linux 关 JIT
    steelix
    tldr
    tokei
    tombi
    tree
    unar # let 里的版本：Linux 上带 gnustep-base 补丁
    unzip
    uv
    viddy
    vim
    vscode-json-languageserver
    wakatime-cli
    wget
    yazi
    yq-go
    zellij
    zip
  ];
}
