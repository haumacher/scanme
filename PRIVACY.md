# Privacy policy of ScanMe

As of December 24, 2026

ScanMe has no server of its own, needs no account, shows no advertising and does not track you.
Its developer receives neither your scans nor your settings.

## Your scans

Pages come from the scanner you chose or from the camera and are processed on your device. They
are sent only to the destination you set up, or to the app you pick in the share dialog, when you
finish a document. What happens to them there is up to the operator of that destination or app.

## The camera

The camera is used to take pictures of pages and to read QR codes, only while the page of ScanMe
for it is open. Pictures are processed on your device.

## The local network

ScanMe searches the local network for scanners and talks to the one you chose. Many scanners
offer only connections that are not encrypted, so that pages can cross your local network in
plain form. Destinations are reached encrypted, unless you type in an address with `http://`.

## Settings and passwords

Scanner profiles and destinations are kept on your device; passwords, tokens and keys in the
secure storage of the system. On a Linux computer without such a storage they are kept
unencrypted in a file only you can read. If the backup of your system is switched on, it may
include data of ScanMe. Removing the app from a phone removes its data there.

## Reading QR codes

On Android and iOS, ScanMe reads QR codes on the device with a library of the system or of Google.
On Android this is Google ML Kit. The picture is not sent anywhere, but ML Kit sends Google
information about the device and the app, an ID of the installation, and data on performance and
errors, for diagnostics and usage analytics. Google describes this in
<https://developers.google.com/ml-kit/android-data-disclosure>.

## Contact

Questions can be asked at <https://github.com/haumacher/scanme/issues>.
