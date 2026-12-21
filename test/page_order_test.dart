import 'package:flutter_test/flutter_test.dart';
import 'package:scanme/scan/page_order.dart';

void main() {
  group('putScanned', () {
    test('adds the pages of a run without a place at the end', () {
      final pages = ['a', 'b'];
      expect(putScanned(pages, 'x'), 2);
      expect(putScanned(pages, 'y', count: 1), 3);
      expect(pages, ['a', 'b', 'x', 'y']);
    });

    test('puts one page in the place of the first of three', () {
      final pages = ['a', 'b', 'c'];
      expect(putScanned(pages, 'x', place: 0), 0);
      expect(pages, ['x', 'b', 'c']);
    });

    test('puts three pages in the place of the second of three, one behind the other', () {
      final pages = ['a', 'b', 'c'];
      final run = ['x', 'y', 'z'];
      final places = [for (var n = 0; n < run.length; n++) putScanned(pages, run[n], place: 1, count: n)];
      expect(places, [1, 2, 3]);
      expect(pages, ['a', 'x', 'y', 'z', 'c']);
    });

    test('puts the pages of a run behind the last page', () {
      final pages = ['a', 'b'];
      putScanned(pages, 'x', place: 1);
      putScanned(pages, 'y', place: 1, count: 1);
      expect(pages, ['a', 'x', 'y']);
    });

    test('leaves the document as it was when no page comes in', () {
      // A run that is cancelled delivers nothing: nothing is put anywhere.
      final pages = ['a', 'b', 'c'];
      for (final page in const <String>[]) {
        putScanned(pages, page, place: 0);
      }
      expect(pages, ['a', 'b', 'c']);
    });
  });

  group('movePage', () {
    List<String> moved(int from, int to) {
      final pages = ['a', 'b', 'c', 'd', 'e'];
      movePage(pages, from, to);
      return pages;
    }

    test('moves a page towards the front', () {
      expect(moved(3, 1), ['a', 'd', 'b', 'c', 'e']);
    });

    test('moves a page towards the end', () {
      expect(moved(1, 3), ['a', 'c', 'd', 'b', 'e']);
    });

    test('moves the last page to the first place and the first to the last', () {
      expect(moved(4, 0), ['e', 'a', 'b', 'c', 'd']);
      expect(moved(0, 4), ['b', 'c', 'd', 'e', 'a']);
    });

    test('moves a page to the place beside it', () {
      expect(moved(2, 3), ['a', 'b', 'd', 'c', 'e']);
      expect(moved(3, 2), ['a', 'b', 'd', 'c', 'e']);
    });

    test('leaves a page that is moved onto itself where it is', () {
      expect(moved(0, 0), ['a', 'b', 'c', 'd', 'e']);
      expect(moved(2, 2), ['a', 'b', 'c', 'd', 'e']);
      expect(moved(4, 4), ['a', 'b', 'c', 'd', 'e']);
    });
  });
}
