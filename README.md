# ScanMe

ScanMe scans paper with a network scanner and sends the pages to a document application running
somewhere else.

The scanner and the device ScanMe runs on are in the same local network, or the scanner is plugged
into it. ScanMe drives the scanner and fetches the pages, so that the application on the remote
server needs no access to the scanner.

## Ways to reach a scanner

- **eSCL (AirScan)** over HTTP, found by mDNS. Works on every platform, the phone included.
- **SANE** through the program `scanimage`, on Linux only. That covers USB scanners and every
  network scanner SANE has a driver for.

Not every network scanner speaks eSCL: some offer WSD-Scan only. Those work through SANE on Linux,
but not yet from a phone.

## State

- Finding scanners (mDNS, SANE) and typing in the address of an eSCL scanner by hand.
- Scanning from the glass plate or the document feeder and showing the pages.
- Not yet: sending the pages to a server, WSD-Scan.

## Layout

- `lib/scan/scanner.dart` – what a scanner is, whatever way it is reached.
- `lib/scan/sane_scanner.dart` – scanning through SANE.
- `lib/escl/escl_client.dart` – the eSCL protocol, plain Dart.
- `lib/escl/scanner_discovery.dart` – finding eSCL scanners in the local network.
- `lib/main.dart` – the user interface.

## Platforms

Android, iOS, Linux and Windows. On Linux, finding eSCL scanners needs a running `avahi-daemon`,
and SANE scanners need `scanimage` (package `sane-utils`).

    flutter run -d linux
    flutter test
    dart run tool/sane_scan.dart page.jpg   # one page from the first SANE scanner
