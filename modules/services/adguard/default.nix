{
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.systemOptions.services.adguard.enable {
    services.adguardhome = {
      enable = true;
      mutableSettings = false;
      host = "127.0.0.1";
      port = 3000;
      settings = {
        dns = {
          bind_hosts = [ "127.0.0.1" ];
          port = 5353;
          # Every LAN and Wi-Fi query arrives from nu's dnsmasq on loopback, so
          # AdGuard's per-client limit (20 a second) would be one budget for the
          # whole network, with the excess silently dropped.
          ratelimit_whitelist = [ "127.0.0.1" ];
          upstream_dns = [
            "1.1.1.1"
            "8.8.8.8"
          ];
          bootstrap_dns = [
            "1.1.1.1"
            "8.8.8.8"
          ];
        };
        filtering.filtering_enabled = true;
      };
    };
  };
}
