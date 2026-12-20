# ScanMe

ScanMe scans paper with a network scanner and sends the pages to a document application running
somewhere else.

The scanner and the device ScanMe runs on are in the same local network, or the scanner is plugged
into it. ScanMe drives the scanner and fetches the pages, so that the application on the remote
server needs no access to the scanner.

## Ways to reach a scanner

- **eSCL (AirScan)** over HTTP, found by mDNS. Works on every platform, the phone included.
- **WSD-Scan** (Web Services on Devices), SOAP over HTTP, found by WS-Discovery. Works on every
  platform as well. Many devices that do not speak eSCL speak this.
- **The camera** of a phone, with the document camera of the system (ML Kit on Android, VisionKit
  on iOS) finding the edges of the paper and straightening the picture.
- **SANE** through the program `scanimage`, on Linux only. That covers USB scanners and every
  network scanner SANE has a driver for.

An address typed in by hand is asked for eSCL first and for WSD then.

A WSD scanner is searched for in two ways, because a question to the whole network is not always
answered: with such a question (multicast), and by asking every printer or scanner that announces
itself by mDNS directly. On iOS the first way needs the entitlement
`com.apple.developer.networking.multicast` that Apple grants on request; the second does not.

## Scanner profiles

A scanner is set up as a profile: a name, the scanner, and how to scan with it (glass or feeder,
color or gray, resolution, paper size). The same scanner can be set up several times, for example
once in gray for letters and once in color for photos, and the profile to scan with is chosen
from a menu.

Three things can be done to a page after the scan:

- **Straighten** turns a paper that lies askew on the glass upright, by up to 45 degrees. The
  angle is found from the lines of the text and the edges of the sheet. It cannot tell top from
  bottom: a paper lying upside down stays upside down.
- **Trim to the paper** cuts the empty glass away, for a receipt that is smaller than the paper
  size. What counts is everything that stands out from the lid of the scanner.
- **Fill dark rims** paints what is left of a dark background along the edges in the color of
  the paper beside it. That is meant for the camera, which does not cut a page out exactly.

A page that came out lying on its side or upside down is turned with the buttons above it, in
quarter turns. The turn is only noted and worked into the picture when the page is handed on, so
that turning costs no quality.

## State

- Finding scanners (mDNS, WS-Discovery, SANE) and typing in the address of a network scanner by hand.
- Setting up profiles, scanning with the profile chosen and showing the pages.
- Not yet: sending the pages to a server.

## Layout

- `lib/scan/scanner.dart` – what a scanner is, whatever way it is reached.
- `lib/scan/scan_options.dart` – how a page is to be scanned, whatever the scanner.
- `lib/scan/sane_scanner.dart` – scanning through SANE.
- `lib/scan/camera_scanner.dart` – scanning with the camera of a phone.
- `lib/scan/trim.dart`, `lib/scan/edges.dart`, `lib/scan/page_processing.dart` – what is done to
  a page after the scan.
- `lib/escl/escl_client.dart` – the eSCL protocol, plain Dart.
- `lib/escl/scanner_discovery.dart` – finding eSCL scanners in the local network.
- `lib/wsd/wsd_client.dart` – the WSD-Scan protocol, plain Dart.
- `lib/wsd/wsd_discovery.dart` – finding WSD scanners in the local network.
- `lib/wsd/soap.dart` – the pieces of SOAP that WSD needs.
- `lib/profile/` – the profiles and where they are kept.
- `lib/ui/` – the user interface.
- `assets/icon/` – the logo. The launcher icons are generated from it with
  `dart run flutter_launcher_icons`.

## Platforms

Android, iOS, Linux and Windows. On Linux, finding eSCL scanners needs a running `avahi-daemon`,
and SANE scanners need `scanimage` (package `sane-utils`).

    flutter run -d linux
    flutter test
    dart run tool/sane_scan.dart page.jpg   # one page from the first SANE scanner
    dart run tool/wsd_scan.dart page.jpg    # one page from the first WSD scanner
    dart run tool/wsd_scan.dart page.jpg 192.168.1.50   # one page from the scanner at an address
