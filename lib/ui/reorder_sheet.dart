import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../scan/scanned_page.dart';

/// Opens a sheet that shows the [pages] of a document as small pictures, to be dragged to
/// another place. The page [marked] carries a frame, so that the user finds the page the sheet
/// was opened from, and the sheet shows it when it opens.
///
/// Every drop is told to [onMove] at once, which moves the page in [pages]; the sheet shows
/// [pages] as they are then. There is nothing to take back when the sheet closes. The result
/// completes when the sheet is gone from the screen, not when it begins to leave.
Future<void> showReorderSheet(
  BuildContext context, {
  required List<ScannedPage> pages,
  required ScannedPage marked,
  required void Function(int from, int to) onMove,
}) {
  // As showModalBottomSheet does it, which does not say when the sheet is gone. The caller
  // scrolls the list of pages then; scrolling it under a sheet that is still leaving, after its
  // pages have changed, makes Flutter fail where it describes the screen for screen readers.
  final navigator = Navigator.of(context);
  final localizations = MaterialLocalizations.of(context);
  final route = ModalBottomSheetRoute<void>(
    builder: (_) => _ReorderSheet(pages: pages, marked: marked, onMove: onMove),
    capturedThemes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(localizations.bottomSheetLabel),
    modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
  );
  navigator.push(route);
  return route.completed;
}

class _ReorderSheet extends StatefulWidget {
  const _ReorderSheet({required this.pages, required this.marked, required this.onMove});

  final List<ScannedPage> pages;
  final ScannedPage marked;
  final void Function(int from, int to) onMove;

  @override
  State<_ReorderSheet> createState() => _ReorderSheetState();
}

class _ReorderSheetState extends State<_ReorderSheet> {
  /// The room around the grid and between its tiles.
  static const _rim = 16.0, _gap = 12.0;

  /// The width of a tile over its height: an upright sheet with its number below.
  static const _tileAspect = 0.62;

  /// Where the grid stands; made when the grid is laid out first, so that it starts at the
  /// marked page.
  ScrollController? _scroll;

  /// The page that is dragged, `null` while none is.
  ScannedPage? _held;

  /// Moves the grid when a page is dragged to its upper or lower rim; `null` while none is
  /// dragged.
  EdgeDraggingAutoScroller? _scroller;

  /// The place around the pointer that is to stay inside of the grid while a page is dragged.
  Rect _pointer = Rect.zero;

  @override
  void dispose() {
    _scroller?.stopAutoScroll();
    _scroll?.dispose();
    super.dispose();
  }

  void _dragStarted(ScannedPage page, BuildContext tile) {
    setState(() => _held = page);
    _scroller = EdgeDraggingAutoScroller(
      Scrollable.of(tile),
      velocityScalar: 50,
      // The pointer rests while the grid moves under it: ask again.
      onScrollViewScrolled: () => _scroller?.startAutoScrollIfNecessary(_pointer),
    );
  }

  /// Follows the pointer that drags a page. The grid itself listens, not the page: a page that
  /// the grid has moved far out of sight is no longer there to be told.
  void _pointerMoved(PointerMoveEvent event) {
    _pointer = Rect.fromCenter(center: event.position, width: 1, height: 96);
    _scroller?.startAutoScrollIfNecessary(_pointer);
  }

  void _pointerGone(PointerEvent event) {
    if (_held != null) {
      setState(() => _held = null);
    }
    _scroller?.stopAutoScroll();
    _scroller = null;
  }

  void _move(int from, int to) {
    widget.onMove(from, to);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FractionallySizedBox(
      heightFactor: 0.9,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(_rim, 0, _rim, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Reorder', style: theme.textTheme.titleMedium),
                      Text(
                        'Drag a page to its place. With a finger, hold it first.',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              ],
            ),
          ),
          Expanded(child: LayoutBuilder(builder: _grid)),
        ],
      ),
    );
  }

  Widget _grid(BuildContext context, BoxConstraints constraints) {
    final pages = widget.pages;
    final columns = math.max(2, constraints.maxWidth ~/ 130);
    final width = (constraints.maxWidth - 2 * _rim - (columns - 1) * _gap) / columns;
    final tile = Size(width, width / _tileAspect);
    if (_scroll == null) {
      // The row of the marked page stands in the middle, as far as the grid reaches.
      final at = pages.indexWhere((each) => identical(each.raw, widget.marked.raw));
      final rows = (pages.length / columns).ceil();
      final all = 2 * _rim + rows * tile.height + (rows - 1) * _gap;
      final top = _rim + (math.max(at, 0) ~/ columns) * (tile.height + _gap);
      final most = math.max(0.0, all - constraints.maxHeight);
      _scroll = ScrollController(
        initialScrollOffset: (top - (constraints.maxHeight - tile.height) / 2).clamp(0.0, most),
      );
    }
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return Listener(
      onPointerMove: _pointerMoved,
      onPointerUp: _pointerGone,
      onPointerCancel: _pointerGone,
      child: GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(_rim),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: _gap,
          crossAxisSpacing: _gap,
          childAspectRatio: _tileAspect,
        ),
        itemCount: pages.length,
        itemBuilder: (context, index) {
          final page = pages[index];
          final small = _SmallPage(
            page,
            number: index + 1,
            marked: identical(page.raw, widget.marked.raw),
            // As many dots as the tile has at its longer side, whichever way the page is turned.
            dots: (tile.height * ratio).round(),
          );
          Widget dragged({required bool byTouch, required Widget child}) => _PageDraggable(
            byTouch: byTouch,
            data: index,
            feedback: Material(
              elevation: 8,
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.fromSize(size: tile, child: small),
            ),
            onDragStarted: () => _dragStarted(page, context),
            child: child,
          );
          return DragTarget<int>(
            onWillAcceptWithDetails: (details) => details.data != index,
            onAcceptWithDetails: (details) => _move(details.data, index),
            builder: (context, candidates, _) => Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                dragged(
                  byTouch: true,
                  child: dragged(
                    byTouch: false,
                    // The page that is dragged stays in its place, pale, until it is dropped.
                    child: identical(_held?.raw, page.raw) ? Opacity(opacity: 0.3, child: small) : small,
                  ),
                ),
                // Where the page lands: before this one if it comes from behind, else behind it.
                if (candidates.isNotEmpty)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: candidates.first! < index ? null : -(_gap + 4) / 2,
                    right: candidates.first! < index ? -(_gap + 4) / 2 : null,
                    width: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Lets a small page be dragged: with a mouse at once, with a finger or a pen after a long
/// press, so that a move of the finger still scrolls the grid. One of each kind stands around a
/// page, and each listens to its own kind of pointer.
class _PageDraggable extends Draggable<int> {
  const _PageDraggable({
    required this.byTouch,
    required super.data,
    required super.feedback,
    required super.child,
    super.onDragStarted,
  });

  /// Whether this one listens to everything but a mouse.
  final bool byTouch;

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) {
    if (!byTouch) {
      return ImmediateMultiDragGestureRecognizer(supportedDevices: const {PointerDeviceKind.mouse})
        ..onStart = onStart;
    }
    return DelayedMultiDragGestureRecognizer(
        supportedDevices: {
          for (final kind in PointerDeviceKind.values)
            if (kind != PointerDeviceKind.mouse) kind,
        },
      )
      ..onStart = (position) {
        final drag = onStart(position);
        if (drag != null) {
          HapticFeedback.selectionClick();
        }
        return drag;
      };
  }
}

/// A page as a small picture, turned as in the document, with its number below.
class _SmallPage extends StatelessWidget {
  const _SmallPage(this.page, {required this.number, required this.marked, required this.dots});

  final ScannedPage page;
  final int number;

  /// Whether this is the page the sheet was opened from.
  final bool marked;

  /// The number of dots the picture is unpacked with at its longer side.
  final int dots;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // The picture is unpacked small: a page as scanned has a hundred times the dots shown here.
    final upright = page.aspect <= 1;
    final lying = page.quarterTurns.isOdd;
    return Column(
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: page.aspect,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: marked ? colors.primary : colors.outlineVariant,
                    width: marked ? 3 : 1,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: RotatedBox(
                    quarterTurns: page.quarterTurns,
                    child: Image.memory(
                      page.jpeg,
                      // The longer side as shown is the height of the picture as kept, if the
                      // page is upright and not turned, or lies and is turned.
                      cacheHeight: upright != lying ? dots : null,
                      cacheWidth: upright != lying ? null : dots,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$number',
          style: theme.textTheme.labelLarge?.copyWith(
            color: marked ? colors.primary : colors.onSurfaceVariant,
            fontWeight: marked ? FontWeight.bold : null,
          ),
        ),
      ],
    );
  }
}
