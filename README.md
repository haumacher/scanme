# ScanMe

ScanMe scans paper with a network scanner or the camera of a phone and sends the pages as a PDF
to a folder, an online disk, a document archive, a document application or another app.

The scanner and the device ScanMe runs on are in the same local network, or the scanner is plugged
into it. ScanMe drives the scanner and fetches the pages, so that a server somewhere else needs
no access to the scanner.

## Ways to reach a scanner

- **eSCL (AirScan)** over HTTP, found by mDNS. Works on every platform, the phone included.
- **WSD-Scan** (Web Services on Devices), SOAP over HTTP, found by WS-Discovery. Works on every
  platform as well. Many devices that do not speak eSCL speak this.
- **The camera** of a phone. ScanMe takes the picture itself, on a page with nothing but the
  view of the camera, the release and the light, and finds the sheet in the picture afterwards.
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

### One page, whatever it came from

A page is kept as the scanner or the camera delivered it, together with the four corners of the
paper in it. The paper inside the corners is what is shown and sent: cut out, turned upright, and
with the slant of a photo taken out. The corners are found when the page comes in:

- In a scan, from what stands out from the lid of the scanner. **Straighten** turns a paper that
  lies askew on the glass upright, by up to 45 degrees; the angle is found from the lines of the
  text and the edges of the sheet. **Trim to the paper** leaves the empty glass out, for a receipt
  that is smaller than the paper size. Both are settings of the profile.
- In a photo, by the edges of the sheet: four straight lines that are brighter on the same side
  each and enclose a good part of the picture. A dark table under a white paper makes that easy,
  but a white sheet on a table nearly as bright is found as well as long as its edge or its shadow
  shows. A line counts as an edge only if what lies inside of it looks like the sheet and what lies
  beyond it does not: the edge of the table, a keyboard beside the sheet or a line of print are
  straight as well. A sheet that reaches out of the picture on one side, as a long receipt, ends
  at the rim of the picture. Where no four such lines are found, the largest bright patch with
  four corners is taken;
  where there is none either, the whole photo is the page. The same search runs on the live view
  of the camera a few times a second and draws the sheet it sees, so that it shows before the
  picture is taken whether the sheet will be found.

Every page has the same buttons above it, whatever it came from:

- **Crop** shows the picture as delivered with the four corners, to be moved with a finger. "Find
  the paper" searches again, "Whole picture" takes everything.
- **Turn left** and **turn right**, in quarter turns. The turn is only noted and worked into the
  picture when the page is handed on, so that turning costs no quality.
- **Remove** takes the page out of the document.
- **More** (⋮) opens a menu with two entries:
  - **Scan again** scans with the profile chosen and puts the result in the place of the page, for
    a page that turned out badly. The old page stays until the new one is there, and stays for
    good if the scan is cancelled or fails. The new page is as the profile delivers it: crop and
    turn of the old one are not taken over. If the feeder delivers several pages, the first one
    takes the place and the others follow right behind it.
  - **Reorder…** opens a sheet with all pages as small pictures. A page is dragged to its place,
    with a mouse at once, with a finger after a long press, so that a move of the finger scrolls
    the pictures; a line shows where the page lands, and held at the upper or lower rim it makes
    the pictures move on. Every drop changes the document at once, and the numbers count anew. The
    page the sheet was opened from has a frame, also after it was moved, and is the one the list
    of pages shows when the sheet is closed with "Done".

Crop and the turns do not touch the picture as delivered, so that each of them can be done again.
While a scan runs, no page is removed, scanned again or moved.

Two more settings of a profile: **Fill dark rims** paints what is left of a dark ground along the
edges in the color of the paper beside it, for a sheet whose corners were not hit exactly. How
bright the paper is, is measured place by place, so that paper lying in the shade is no rim; print
that the edge of the picture cuts through stays, and so does what is dark far into the page.
**Turn every page** turns by a quarter to the left or the right or upside down, for a scanner the
paper always lies the same wrong way on. It cannot be told top from bottom by itself.

## State

- Finding scanners (mDNS, WS-Discovery, SANE) and typing in the address of a network scanner by hand.
- Setting up profiles, scanning with the profile chosen and showing the pages.
- Sending a document to a destination, see below. ScanMe knows no application in particular: an
  application that wants scans offers a folder over WebDAV and shows a code to connect.
- Not yet: opening ScanMe from a connect link on Linux and Windows.

## Destinations

A scan is sent to a destination: a place set up once under a name. The button "Settings" of the
app bar opens a menu with the scanners and the destinations.

The flow is the same whatever takes the picture, a scanner or the camera: the pages come up on
the screen, large, each with buttons that turn it or take it out; "Page" scans a further page of
the same document; "Done" closes the document. A page that comes in is shown without scrolling:
the list moves so that it starts at the top, and follows every page a feeder delivers. The camera
takes one picture at a time, so that pages are added in one place only. When the document is
closed, it goes to the place the scanner profile names, or, with "Ask every time", the question
where to comes up, offering the destinations. Once the document has arrived the screen is free
for the next one; if it has not, the pages stay and Done tries again.

A destination says how a scan sent there is called: a pattern that may hold `{date}`
(2026-12-20), `{time}` (140307), `{year}`, `{month}`, `{day}` and `{profile}`, the name of the
scanner profile. The pattern is `Scan_{date}_{time}` unless set otherwise, and the ending of the
file is added. The name is taken as it is; a destination can instead ask for it every time, the
name of the pattern being proposed.

A destination takes a scan as one PDF with all pages, or as one JPEG picture per page. The PDF
holds the pictures as scanned, without compressing them a second time, and its pages are as large
as the paper was (dots divided by dots per inch). A photo of the camera has no such measure: its
longer side becomes that of A4.

- **Share** opens the share dialog of the system and so reaches mail, messengers and every app
  that takes files. Android, iOS and Windows; a Linux desktop has no such dialog. On a phone it is
  set up from the start.
- **Folder**. On Android the folder is chosen with the storage access framework, which also shows
  the online disks whose apps are installed (Google Drive, Nextcloud, OneDrive, …); ScanMe keeps the
  right to write there. On Linux and Windows it is a directory, for example one that is kept in
  step with an online disk. Not on iOS, where "Save to Files" of the share dialog does the same.
- **WebDAV**: Nextcloud, ownCloud, a NAS, many online disks. The address is that of the folder
  (Nextcloud: `https://host/remote.php/dav/files/USER/Scans`), with a user name and best an app
  password. A missing folder is made.
  For Nextcloud there is a shorter way: under Settings, Security, Nextcloud creates an app
  password and shows it as "QR code for mobile apps". On a phone, "Scan a QR code" where a
  destination is added reads it; anywhere, the text of the code
  (`nc://login/user:…&password:…&server:…`) can be pasted into the address. ScanMe asks the server
  for the user ID of the account and fills in the folder `Scans` of it.
- **Paperless-ngx**: the address of the archive and an API token. The scan is handed to the
  consumer of Paperless, its name becomes the title.
- **HTTP upload**: any server that takes a file with `PUT` (the name of the file is added to the
  address, or put where `{name}` stands) or as a form with `POST`, optionally with an
  `Authorization` header.
- **SFTP**: a directory of a machine reached over SSH. ScanMe signs in with a key, with a password,
  or with both. A key is made by ScanMe (Ed25519), pasted, or on a computer read from a file such
  as `~/.ssh/id_ed25519`; one locked with a passphrase is taken together with it. The setup page
  shows the public part of the key to be added to `.ssh/authorized_keys` on the machine. The key
  of the machine is remembered the first time; a machine that shows another key later is not
  talked to.
- **S3 bucket**: Amazon S3 and every store that speaks its protocol (MinIO, Backblaze B2,
  Cloudflare R2, Wasabi, Google Cloud Storage with its interoperability keys). Requests are signed
  with AWS Signature Version 4.

A file that is there already is not written over in a folder, over WebDAV and over SFTP: the new
one gets a number (`Scan_2.pdf`). An S3 bucket and an HTTP server decide that themselves.

Passwords, tokens and secret keys are kept in the keyring of the system (see below),
everything else in the settings of the program. An address without `https://` in front means
`https`; plain `http` is taken as typed, so type it only for a server in your own network.

"Try the connection" asks the server without sending anything. The same can be done without the
user interface:

    dart run tool/send_to.dart webdav '{"url":"https://host/dav/Scans","user":"me","password":"…"}' scan.pdf

## Connecting to a server with a code

A server can hand the settings of a destination over in one line of text, shown as QR code:
"Scan a QR code" where a destination is added reads it with the camera, and the settings are
filled in to be looked at and saved. The line can be pasted into the address field as well. Two
forms are understood, both for the kind WebDAV:

- **A WebDAV folder:** `davs://<name>:<password>@<server>/<folder>/#<what to call it>`. `dav` and
  `davs` are what the file managers of Linux desktops call WebDAV over HTTP and over HTTPS;
  `webdav` and `webdavs` mean the same. The password is best one the server made for this device
  alone, which can be taken back there; name and password are written with `%` before what has a
  meaning in an address. On Android and iOS, scanning such a code with the camera app opens
  ScanMe. This is how a document application connects ScanMe: it offers its inbox as a WebDAV
  folder, makes an access token and shows the code.
- **Nextcloud:** the code "Show QR code for mobile apps" of an app password,
  `nc://login/user:…&password:…&server:…`. ScanMe asks the server for the folder of the account.

A code for a destination that is set up already brings that one up to date instead of adding a
second one, for example after the server made a new password: its settings page opens with the
settings of the code, and its name, its format and how it names scans stay. A destination is the
one of the code if it is of the same kind and has the same address of the folder and the same
user name. That holds for a code scanned in ScanMe, for one the camera app opens ScanMe with, and
for the text of a code pasted where a destination is added.

Secrets are kept in the keyring of the system (Keystore, Keychain, the credential store of Windows,
the secret service of a Linux desktop through libsecret), everything else in the settings of the
program. Where a Linux machine has no secret service that can be used, they are kept
**unencrypted** in the file `secrets.json` in the application support directory
(`~/.local/share/de.haumacher.scanme/`), readable by the owner only (mode 600). Once that file
exists it stays in use.

## Layout

- `lib/scan/scanner.dart` – what a scanner is, whatever way it is reached.
- `lib/scan/scan_options.dart` – how a page is to be scanned, whatever the scanner.
- `lib/scan/sane_scanner.dart` – scanning through SANE.
- `lib/scan/camera_scanner.dart`, `lib/ui/camera_page.dart` – taking a picture with the camera of a
  phone.
- `lib/scan/quad.dart` – the four corners of the paper in a picture, and cutting the paper out as
  a rectangle.
- `lib/scan/paper_finder.dart` – finding a sheet in a photo and in the live view of the camera.
- `lib/scan/scanned_page.dart` – a page of a document: the picture as delivered, the corners, the
  turn.
- `lib/scan/page_order.dart` – where a page that comes in goes, and moving a page to another place.
- `lib/ui/crop_page.dart` – moving the corners of the paper.
- `lib/ui/reorder_sheet.dart` – dragging the pages of a document into another order.
- `lib/scan/trim.dart`, `lib/scan/edges.dart`, `lib/scan/page_processing.dart` – what is done to
  a page after the scan.
- `lib/escl/escl_client.dart` – the eSCL protocol, plain Dart.
- `lib/escl/scanner_discovery.dart` – finding eSCL scanners in the local network.
- `lib/wsd/wsd_client.dart` – the WSD-Scan protocol, plain Dart.
- `lib/wsd/wsd_discovery.dart` – finding WSD scanners in the local network.
- `lib/wsd/soap.dart` – the pieces of SOAP that WSD needs.
- `lib/output/pdf.dart`, `lib/output/jpeg_info.dart` – a PDF document made of JPEG pictures.
- `lib/output/scan_files.dart` – the files a scan is handed on as, and their names.
- `lib/destination/destination.dart` – what a destination is and what a kind of destination has to
  say: the settings it asks for, how files get there.
- `lib/destination/*_destination.dart` – the kinds; those for servers are plain Dart.
- `lib/destination/destination_store.dart` – the destinations and how they are remembered.
- `lib/ui/qr_scan_page.dart` – reading a QR code with the camera of a phone.
- `lib/ui/destinations_page.dart`, `lib/ui/destination_edit_page.dart`, `lib/ui/deliver_dialog.dart` –
  setting destinations up and sending to one. The settings page is drawn from what the kind asks for.
- `android/app/src/main/kotlin/…/MainActivity.kt` – choosing a folder and writing into it on Android.
- `lib/profile/` – the profiles and where they are kept.
- `lib/ui/` – the user interface.
- `lib/storage/stores.dart`, `lib/storage/app_stores.dart` – the settings and the keyring of the system.
- `lib/storage/file_secret_store.dart` – the file that stands in for a missing keyring.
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
    dart run tool/send_to.dart sftp '{"host":"nas","user":"me","password":"…"}'   # try a destination

How a version is released and published on Google Play is described in [RELEASE.md](RELEASE.md),
what ScanMe does with data in [PRIVACY.md](PRIVACY.md).
