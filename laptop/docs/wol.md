# Wake-on-LAN from full shutdown (found 2026-12-01)

- Ethernet: `enp7s0f1`, MAC 08:97:98:72:70:93, driver r8169, DHCP name `predator_lan` (192.168.1.13).
- BIOS "Wake on LAN" Enabled. Linux: `Wake-on: g`, device wakeup `enabled`, NetworkManager wake-on-lan `magic`, no TLP.
- Still did not wake: packets from the Pi (UDP 192.168.1.255:9/7) and the router (`wol` on br0) both ignored.
- Cause: the chip is a Realtek RTL8411B, card reader (07:00.0, rtsx_pci) + Ethernet (07:00.1) in one. At poweroff
  rtsx_pci powers the chip down, which cuts the Ethernet's standby power too.
- Proof: `echo 0000:07:00.0 | sudo tee /sys/bus/pci/drivers/rtsx_pci/unbind; sudo poweroff`, then a magic packet woke it.
- Fix: `src/cardreader-power unbind` at shutdown (systemd unit) and before hibernate (system-sleep hook).

## Verified 2026-12-01
After `sudo ./install.sh`: `sudo poweroff` (log: `unbound 0000:07:00.0`), then 3 magic packets from the Pi only
(UDP 192.168.1.255:9) woke it; ping after ~30 s, then ssh and claude-remote (`Connected`) up with nobody logged in.
Hibernate: not tested yet.
