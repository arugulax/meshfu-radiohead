# ADS-B module

Receives aircraft position broadcasts on 1090 MHz. Receive-only.

Needs: an RTL-SDR USB dongle (RTL2832U) and a 1090 MHz antenna. The LoRa sticks cannot do this.

    sudo radiohead-adsb on        # start now and at every boot; opens the two feed ports to the management addresses
    sudo radiohead-adsb off
    radiohead-adsb status

Feeds, reachable only from the management addresses set at first boot:
- port 30005: Beast binary (what tar1090, readsb and most aircraft displays take as input)
- port 30003: SBS / BaseStation text

Optional settings in /data/radiohead/adsb.env (create it; restart the service after a change):
    ADSB_GAIN=auto          # or a number such as 49.6
    ADSB_DEVICE=0           # dongle index or serial, when more than one SDR is plugged in
    ADSB_EXTRA=--lat 0.0 --lon 0.0       # your receiver's position, enables range statistics

Status: installed, off by default, not yet tested with a dongle on the Pi.
