{
  pkgs,
  lib,
  config,
  ...
}:
{
  config =
    lib.mkIf
      (config.systemOptions.deviceType.desktop.enable || config.systemOptions.deviceType.laptop.enable)
      {
        services.displayManager.noctalia-greeter = {
          enable = true;
          passwordlessSyncUsers = builtins.attrNames (
            lib.filterAttrs (_: user: user.isNormalUser) config.users.users
          );
        };

        programs.niri = {
          enable = true;
        };

        # Nautilus 51, when launched while an instance is already running,
        # adds a tab to the last window instead of opening a new window, and
        # the preferences schema has no key for it; --new-window is the only
        # way out. Wrapping the binary keeps every launch path — app
        # launcher, xdg-open, udiskie — on fresh windows.
        nixpkgs.overlays = [
          (_: prev: {
            nautilus = prev.symlinkJoin {
              name = "nautilus";
              paths = [ prev.nautilus ];
              nativeBuildInputs = [ prev.makeWrapper ];
              postBuild = ''
                wrapProgram $out/bin/nautilus --add-flags "--new-window"
              '';
            };
          })
        ];

        environment.systemPackages = with pkgs; [
          xwayland-satellite
          libnotify
          pix
          nautilus
          file-roller
          glib
          gnome-themes-extra
        ];

        services.upower = {
          enable = true;
          criticalPowerAction = "PowerOff";
        };

        xdg.portal = {
          enable = true;
          extraPortals = with pkgs; [
            xdg-desktop-portal-gnome
            xdg-desktop-portal-gtk
          ];
          config = {
            common = {
              default = [ "gnome" ];
            };
          };
        };

        services.udisks2.enable = true;
        services.gvfs.enable = true;
        programs.dconf.enable = true;
        programs.gnome-disks = {
          enable = true;
        };

        programs.nautilus-open-any-terminal = {
          enable = true;
          terminal = "kitty";
        };

        environment.sessionVariables = {
          NIXOS_OZONE_WL = "1";
          ELECTRON_OZONE_PLATFORM_HINT = "auto";
          XDG_SESSION_TYPE = "wayland";
          XDG_DATA_DIRS = lib.mkBefore [
            "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
            "${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}"
          ];
        };

        programs.ssh.enableAskPassword = false;
      };
}
