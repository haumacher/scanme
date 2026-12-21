/// Puts a page that came in from a run of the scanner into the document [pages] and answers the
/// index it stands at.
///
/// A run that was started for the document as a whole has no [place]: its pages are added at the
/// end. A run that scans a page again has the index of that page as [place]: the first page of
/// the run takes that place, and each further one stands right behind the one before. [count]
/// is the number of pages of the run that came in before this one, and [place] is where the
/// first of them stands by now.
int putScanned<T>(List<T> pages, T page, {int? place, int count = 0}) {
  if (place == null) {
    pages.add(page);
    return pages.length - 1;
  }
  if (count == 0) {
    pages[place] = page;
    return place;
  }
  pages.insert(place + count, page);
  return place + count;
}

/// Moves the page at the index [from] of the document [pages] so that it stands at the index
/// [to] afterwards. The pages between the two move up by one place.
void movePage<T>(List<T> pages, int from, int to) {
  if (from != to) {
    pages.insert(to, pages.removeAt(from));
  }
}
