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
- Connecting to document applications that have a scan inbox (the TopLogic module `tl-scan-inbox`),
  several of them, one being the active one.
- Sending the pages shown to the active application, to a place the application offers or wherever
  the application decides.
- Scanning on request: while ScanMe is open, the active application knows the scanners of the
  profiles set up and can ask one of them to scan. The pages go straight back to the person who asked.
- Not yet: opening ScanMe from a connect link on Linux and Windows, signing in with a redirect to a
  private URI scheme (see below), scanning for an application that is not the active one.

## Connecting to an application

The cloud button in the app bar leads to the connected applications. There are three ways to add
one:

- **Address and sign-in.** Type in the address of the application (`documents.example.com/app`),
  look it up and choose "Sign in". The browser opens, you sign in at the application and allow
  ScanMe to hand in scans. ScanMe gets a token that it renews by itself (OAuth 2.1 with PKCE; ScanMe
  registers itself at the application as a public client).
- **Address and access token.** Create a personal access token with the permission
  `scan-inbox:submit` in the application and paste it below the address. This also works with
  applications that do not let clients sign in.
- **Connect link.** The application shows a link `scanme://connect?url=...&token=...`, also as QR
  code. On a phone, scanning the code with the camera app opens ScanMe; on any device the link can
  be pasted into the address field. ScanMe shows which application answers before it connects. A
  link without a token leads to the sign-in.

The address is reached over `https`. Plain `http` has to be typed in and is taken only for this
machine and for addresses of the local network.

Signing in sends the browser back to a port on `127.0.0.1` that ScanMe opens for that moment. That
needs ScanMe to stay alive while the browser is in front, which a phone does not promise (iOS above
all). The way out is a redirect to a private URI scheme, which the application does not accept yet;
`RedirectStrategy` in `lib/inbox/oauth.dart` is where it goes. Until then the access token or the
connect link is the safe way on a phone.

Tokens are kept in the keyring of the system (Keystore, Keychain, the credential store of Windows,
the secret service of a Linux desktop through libsecret), everything else in the settings of the
program. Where a Linux machine has no secret service that can be used, the tokens are kept
**unencrypted** in the file `secrets.json` in the application support directory
(`~/.local/share/de.haumacher.scanme/`), readable by the owner only (mode 600). Once that file
exists it stays in use.

## Layout

- `lib/scan/scanner.dart` – what a scanner is, whatever way it is reached.
- `lib/scan/scan_options.dart` – how a page is to be scanned, whatever the scanner.
- `lib/scan/scan_mode.dart` – the colors an application asks for: color, gray or black and white.
- `lib/scan/scanner_features.dart` – how a scanner is named towards an application, and whether it
  has a feeder and scans both sides.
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
- `lib/inbox/inbox_client.dart` – the scan inbox protocol, plain Dart: devices, submissions, jobs.
- `lib/inbox/job_poller.dart` – fetching the jobs of an application as long as ScanMe is open.
- `lib/inbox/oauth.dart` – signing in: discovery, client registration, PKCE, the loopback
  redirect, renewing tokens.
- `lib/inbox/endpoint.dart` – from the address a person types to the endpoint of the scan inbox.
- `lib/inbox/connect_link.dart` – reading a connect link.
- `lib/inbox/connection.dart`, `lib/inbox/connection_store.dart` – the connections and how they
  are remembered.
- `lib/storage/app_stores.dart` – the settings and the keyring of the system.
- `lib/storage/file_secret_store.dart` – the file that stands in for a missing keyring.
- `lib/ui/inbox_controller.dart` – keeps the active connection alive: registers the device, hands
  scans in, does the scans the application asks for.
- `lib/ui/connect_page.dart` – the connected applications, and connecting a further one.
- `lib/ui/send_dialog.dart` – sending the pages: where to, how far, what became of them.
- `lib/ui/inbox_widgets.dart` – what the home page shows of all that.
- `assets/icon/` – the logo. The launcher icons are generated from it with
  `dart run flutter_launcher_icons`.

## Platforms

Android, iOS, Linux and Windows. On Linux, finding eSCL scanners needs a running `avahi-daemon`,
and SANE scanners need `scanimage` (package `sane-utils`). Building for Linux needs the headers of
libsecret (package `libsecret-1-dev`), running needs `libsecret-1-0`.

    flutter run -d linux
    flutter test
    dart run tool/sane_scan.dart page.jpg   # one page from the first SANE scanner
    dart run tool/wsd_scan.dart page.jpg    # one page from the first WSD scanner
    dart run tool/wsd_scan.dart page.jpg 192.168.1.50   # one page from the scanner at an address
    dart run tool/inbox_send.dart https://host/app <token> page.jpg   # hand pictures in at a scan inbox
