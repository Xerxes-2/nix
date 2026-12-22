# Automatic panel brightness from the ambient light sensor.
#
# The machine has a working ALS behind the AOP (`aop-sensors-als`, exposed as
# an IIO device); the factory calibration blob that it needs to report real lux
# rather than a constant 0 ships in the vendor firmware package as
# apple/aop-als-cal.bin. Verify both before blaming this module:
#   cat /sys/bus/iio/devices/iio:device*/in_illuminance_input  # must react to light
#   wc -c /lib/firmware/vendor/apple/aop-als-cal.bin
#                                                              # 193 here, 0 means uncalibrated
# If the calibration is missing, it is regenerated from macOS - boot macOS, run
# `curl -L https://alx.sh/dev | bash` and pick "Rebuild vendor firmware
# package", then reboot into NixOS to load the new calibration from the ESP.
{ pkgs, ... }:
let
  # Upstream's own example thresholds. These are *labels*, not brightness
  # values: wluma learns a separate curve per bucket, so the only thing that
  # matters is that the lux boundaries split the day into situations that
  # deserve different brightness. Adding buckets makes it learn more slowly.
  wlumaConfig = (pkgs.formats.toml { }).generate "wluma-config.toml" {
    als.iio = {
      path = "/sys/bus/iio/devices";
      thresholds = {
        "0" = "night";
        "20" = "dark";
        "80" = "dim";
        "250" = "normal";
        "500" = "bright";
        "800" = "outdoors";
      };
    };

    output.backlight = [
      {
        name = "eDP-1";
        path = "/sys/class/backlight/apple-panel-bl";
        # "wayland" would additionally weight the *contents* of the screen
        # (frame capture via wlr-screencopy, reduced to a luma value through
        # Vulkan/Honeykrisp), so a dark terminal gets more backlight than a
        # white page. In practice that made the backlight visibly shift on
        # every window/page change, which was more distracting than helpful -
        # hence ALS-only. Set back to "wayland" to re-enable content-aware
        # adjustment.
        capturer = "none";
      }
    ];

    # /sys/class/leds/kbd_backlight, driven off the same ALS buckets.
    keyboard = [
      {
        name = "kbd";
        path = "/sys/class/leds/kbd_backlight";
      }
    ];
  };
in
{
  # Home Manager has services.wluma, but its unit adds sandboxing and changes
  # Restart to always. Keep this unit until those differences are tested with
  # logind's SetBrightness; switching modules is not part of a schema review.
  #
  # TODO revisit: on wluma bumps - 4.11.1 is well behind upstream main, and the
  # newer config schema is incompatible in both directions
  #   check: nix eval --raw /etc/nixos#nixosConfigurations.asahi.pkgs.wluma.version
  #          then compare against the Configuration section in
  #          https://github.com/max-baz/wluma/blob/<version>/README.md
  #   then:  5.x adds ext-image-copy-capture-v1, an [idle] section (which
  #          overlaps with Noctalia's idle handling) and a per-output `gamma`
  #          flag. That flag matters: newer wluma takes
  #          wlr-gamma-control *exclusively* for its dim/colour-temperature
  #          feature, which would fight Noctalia night light, including Umbriel's
  #          software Gamma fallback. Set `gamma = false` when bumping.
  #   last:  2026-12, nixpkgs 23bf328 里是 4.11.1，上游 latest 发布为 5.0.4。
  #          5.0.4 需要 schema 复查、与 Noctalia 的 idle 调和并设 gamma=false，
  #          当前的 4.x 配置里不能混入任何 5.x 键。服务/ALS 的实机核验本
  #          轮未重做（待验证）。
  xdg.configFile."wluma/config.toml".source = wlumaConfig;

  systemd.user.services.wluma = {
    Unit = {
      Description = "Automatic brightness based on ambient light and screen contents";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.wluma}/bin/wluma";
      Restart = "on-failure";
      RestartSec = 5;
      # Brightness is written through logind's D-Bus SetBrightness rather than
      # sysfs (wluma picks this automatically), so the service needs no
      # privileges and no udev rule - it logs
      #   "Using DBUS for /sys/class/backlight/apple-panel-bl"
      # at debug level when that path is taken.
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  home.packages = [ pkgs.wluma ]; # for the `wluma` CLI
}
