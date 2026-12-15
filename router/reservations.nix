# Fixed leases and local DNS names, by VLAN (site.nix).
# host = "<last octet> <mac>..." gives <host>.<vlan>.internal at 10.0.<vlan id>.<octet>.
# Extra fields pass through to dnsmasq dhcp-host, e.g. id:* to ignore the client ID.
{
  man = {
    gate = "156 1c:2a:a3:1e:87:45 id:*";
  };
  house = {
    anthony-laptop = "70 bc:d0:74:ed:fa:7c 52:74:de:65:ad:4d";
    rx-a1050 = "117 00:a0:de:d3:d2:5c";
    melanies-air = "181 42:85:15:05:98:7c";
  };
  cottage = {
    melanies-air = "60 aa:67:ed:f0:05:3c";
    anthony-laptop = "134 bc:d0:74:ed:fa:7c";
    mac-mini = "140 d0:11:e5:2c:24:d4";
    cottage-yard-cam = "162 58:d8:12:71:98:49";
  };
  security = {
    "3d-printer" = "85 c8:22:02:59:e3:ae";
    living-room = "92 68:39:43:d8:28:58";
  };
  voip = {
    yealink = "76 44:db:d2:63:e6:78";
    gate-access-panel = "132 ec:74:d7:db:fd:66";
  };
  iot = {
    front-opensprinkler = "198 f8:b3:b7:90:a5:fe";
    office-opensprinkler = "99 ec:64:c9:f4:76:54";
    gate-opensprinkler = "107 f8:b3:b7:90:a4:4c";
    living-room-bravia = "152 2c:9c:58:0f:0a:fd";
    cottage-opensprinkler = "200 f8:b3:b7:90:a2:95";
  };
}
