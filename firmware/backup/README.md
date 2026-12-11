# Firmware backup

Read from the Adalight board (Arduino Nano clone, ATmega328P, old bootloader at 57600 baud,
CH340 USB-serial) before reflashing. It is the stock Adalight LEDstream sketch, with the red/green/blue
startup test.

- `current.hex` — the whole 32 KB flash as read, bootloader included
- `current-app.hex` — only the sketch (2986 bytes), for restoring

Restore (quit Ambilight first, it holds the port):

```bash
avrdude -c arduino -p m328p -P /dev/cu.usbserial-11310 -b 57600 -U flash:w:firmware/backup/current-app.hex:i
```
