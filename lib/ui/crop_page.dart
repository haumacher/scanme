import 'package:flutter/material.dart';

import '../output/jpeg_info.dart';
import '../scan/page_processing.dart';
import '../scan/quad.dart';
import '../scan/scanned_page.dart';

/// What the user has decided on the [CropPage]: the corners of the paper, `null` for the whole
/// picture.
typedef CropChoice = ({Quad? quad});

/// Shows a page as the scanner or the camera delivered it, with the four corners of the paper
/// to be moved. Results in a [CropChoice], or in `null` if the user leaves things as they are.
///
/// The same page serves a photo and a scan: the corners cut the paper out, turn it upright and
/// take the slant out of a photo.
class CropPage extends StatefulWidget {
  const CropPage({super.key, required this.page});

  final ScannedPage page;

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  late Quad _quad = widget.page.quad ?? Quad.whole;
  bool _searching = false;
  String? _message;

  /// The half of the side of the square a corner is touched at.
  static const _reach = 28.0;

  Future<void> _find() async {
    setState(() {
      _searching = true;
      _message = null;
    });
    final found = await findPageQuad(widget.page.raw, photo: widget.page.photo);
    if (!mounted) {
      return;
    }
    setState(() {
      _searching = false;
      if (found == null) {
        _message = widget.page.photo
            ? 'No sheet stands out in the picture. Move the corners yourself.'
            : 'Nothing stands out on the glass. Move the corners yourself.';
      } else {
        _quad = found;
      }
    });
  }

  void _apply() {
    if (!_quad.isConvex) {
      setState(
        () => _message =
            'The corners have to go around the paper: top left, top right, bottom right, bottom left.',
      );
      return;
    }
    Navigator.of(context).pop<CropChoice>((quad: _quad.isWhole ? null : _quad));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = JpegInfo.of(widget.page.raw);
    final aspect = info == null || info.height == 0 ? 0.7 : info.width / info.height;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Crop'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(onPressed: _apply, child: const Text('Apply')),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                _message ?? 'Move the corners onto the corners of the paper.',
                style: _message == null
                    ? theme.textTheme.bodyMedium
                    : TextStyle(color: theme.colorScheme.error),
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(_reach),
                child: LayoutBuilder(
                  builder: (context, limits) {
                    // The picture as large as it fits, and the corners on top of it.
                    var width = limits.maxWidth, height = width / aspect;
                    if (height > limits.maxHeight) {
                      height = limits.maxHeight;
                      width = height * aspect;
                    }
                    return Center(
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: Image.memory(
                                widget.page.raw,
                                fit: BoxFit.fill,
                                gaplessPlayback: true,
                                cacheWidth: 1400,
                              ),
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(painter: _QuadPainter(_quad, theme.colorScheme.primary)),
                              ),
                            ),
                            for (var n = 0; n < 4; n++)
                              Positioned(
                                left: _quad.corners[n].x.clamp(0.0, 1.0) * width - _reach,
                                top: _quad.corners[n].y.clamp(0.0, 1.0) * height - _reach,
                                width: 2 * _reach,
                                height: 2 * _reach,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onPanUpdate: (move) => setState(() {
                                    final corner = _quad.corners[n];
                                    _message = null;
                                    _quad = _quad.withCorner(n, (
                                      x: (corner.x.clamp(0.0, 1.0) + move.delta.dx / width).clamp(0.0, 1.0),
                                      y: (corner.y.clamp(0.0, 1.0) + move.delta.dy / height).clamp(0.0, 1.0),
                                    ));
                                  }),
                                  child: Center(
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: theme.colorScheme.primary.withValues(alpha: 0.35),
                                        border: Border.all(color: theme.colorScheme.primary, width: 3),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: _searching ? null : _find,
                    icon: _searching
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_fix_high),
                    label: const Text('Find the paper'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => setState(() {
                      _quad = Quad.whole;
                      _message = null;
                    }),
                    icon: const Icon(Icons.crop_free),
                    label: const Text('Whole picture'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Draws the outline of the paper and dims what lies outside it.
class _QuadPainter extends CustomPainter {
  _QuadPainter(this.quad, this.color);

  final Quad quad;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Path()
      ..addPolygon([
        for (final corner in quad.corners)
          Offset(corner.x.clamp(0.0, 1.0) * size.width, corner.y.clamp(0.0, 1.0) * size.height),
      ], true);
    canvas.drawPath(
      Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), outline),
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );
    canvas.drawPath(
      outline,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.quad != quad || old.color != color;
}
