# ===== 用户 & sops 秘密 =====
{
  config,
  pkgs,
  lib,
  ...
}:
{
  # 声明即真相：mutableUsers=true 时 hashedPasswordFile 对已存在的用户不生效
  # （参 nixpkgs update-users-groups.pl：`if ... && !$spec->{mutableUsers}`），
  # 改 sops 里的哈希不会落地，必须手工 chpasswd——配置变成了“许愿”。
  # 代价：不能再用 passwd 交互改密码，改密码必须走 sops + rebuild。
  users.mutableUsers = false;

  users.groups.ubuntu.gid = 1001;
  users.users.ubuntu = {
    isNormalUser = true;
    uid = 1001;
    group = "ubuntu";
    extraGroups = [ "wheel" ];
    shell = pkgs.fish;
    linger = true; # 开机即拉起 user 服务（容器）
    # 每机一把：私钥永不离开生成它的机器，也永不进任何仓库（含加密仓库）。
    # 丢一台只需吊销对应一行，其余机器不受影响。
    openssh.authorizedKeys.keys = [
      # asahi (Apple Silicon MacBook)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMJYY+oB7f+EX9rSf/KhnBmL0v9fOqMYDIwolS14ap+ xerxes2@asahi->oci 2026-08"
      # cachyos (x86_64)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIOTESA/rYKuqMWmrKy5iUHn8gOMpi3g4TPOAAzf8Trc xerxes2@cachyos->oci 2026-08"
      # darwin (macOS 侧，同一台 MacBook)
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBKe93U8tukqAUuWdVF+c7Swzv0zE6ar5U+nGKNZxOiH xerxes2@darwin->oci 2026-08"
    ];
    hashedPasswordFile = config.sops.secrets."ubuntu-hash".path;
  };
  # 串口控制台救援登录用。密文在公开仓库里，故必须是随机长密码 + yescrypt
  # （旧 sha512crypt 已于 2026-08 连同密码一并轮换）。
  users.users.root.hashedPasswordFile = config.sops.secrets."root-hash".path;

  # sops-nix：secrets 加密进 git（secrets/oci.yaml），主机 ssh ed25519 key 解密。
  # 密码哈希需 neededForUsers（用户创建早于常规 secrets 挂载）。
  # 旧 /etc/secrets/ 观察期后可删。
  sops = {
    defaultSopsFile = ../../secrets/oci.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    secrets = {
      "ubuntu-hash".neededForUsers = true;
      "root-hash".neededForUsers = true;
      "cloudflared-env" = { };
      "wakapi-env" = { };
      "vaultwarden-env" = { };
      "restic-env" = { };
      "restic-password" = { };
      # ntfy-env 给服务端（用户/ACL/令牌），ntfy-token 只给发告警的脚本用；
      # 拆两份是为了让发布方拿不到 admin 的密码哈希。两处的 tk_ 必须一致。
      "ntfy-env" = { };
      "ntfy-token" = { };
      # 黑匣子采集器的 Screeps API token（季节服）。作为 LoadCredential 的源文件，
      # 只给 root 读，服务进程通过 systemd credential 目录拿它。
      "screeps-token" = { };
      # overtick 私服的 Steam Web API key（https://steamcommunity.com/dev/apikey）。
      # 文件内容必须是 `STEAM_KEY=...`，直接作为 systemd EnvironmentFile 使用。
      "steam-key" = { };
    };
  };

  # ssh 仅密钥登录；wheel 组默认仍需密码，只有 ubuntu 自己 NOPASSWD（运维/自动化
  # 免手输 sudo）。这是明知的权衡：ubuntu 身份下被攻陷的进程或泄露的 ssh key
  # 可直接提权到 root；root 的串口救援密码（root-hash）保留，网络挂了还能进控制台。
  # extraRules 默认排在模块生成的 %wheel 规则（mkOrder 600）之后，后匹配优先，
  # 所以这里 NOPASSWD 能盖过 wheelNeedsPassword = true 的默认规则。
  security.sudo.wheelNeedsPassword = true;
  security.sudo.extraRules = [
    {
      users = [ "ubuntu" ];
      commands = [
        {
          command = "ALL";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  programs.fish.enable = true;
  programs.nix-ld.enable = true; # 兼容家目录里非 nix 编译的二进制
}
