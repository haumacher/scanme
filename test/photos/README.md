# Photos for the search for a sheet

`paper_photos_test.dart` measures the detection with these. They are what the search sees of a
photo: gray, 256 dots on the longer side, so small that only large print can still be read, and
without the position and the other data a camera writes into its files. The photos themselves are not
kept here, as this repository is public.

To add one, for example of a sheet that was not found (with ImageMagick):

    convert photo.jpg -auto-orient -colorspace Gray -filter Box -resize 256x256 -strip test/photos/name.png

Then look whether anything private can still be made out, and add the name to `samples` in the test,
with the four corners of the sheet as parts of the width and the height, clockwise. Without corners,
the photo shows no sheet and none may be found.
