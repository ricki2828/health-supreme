// Health Supreme: barcode lookup is cut, and the scanner library with it
// (ML Kit ships Google's logging transport). Same API, no camera.

import 'package:flutter/widgets.dart';

/// Product-barcode formats this app ever scans. A QR code is not a food, so
/// it is deliberately not in this list — see scan_barcode.dart.
enum BarcodeFormat { ean13, ean8, upcA, upcE, dataBar, dataBarExpanded }

/// Why the reader can't show a preview — permission refused, or the device
/// simply has no usable camera.
class BarcodeReaderError {
  const BarcodeReaderError({required this.permissionDenied});
  final bool permissionDenied;
}

typedef BarcodeReaderErrorBuilder = Widget Function(BuildContext, BarcodeReaderError);

/// Camera preview that reports the first detected code and stops. Callers
/// own the sheet chrome; this widget only owns the camera.
class BarcodeReaderWidget extends StatefulWidget {
  const BarcodeReaderWidget({
    super.key,
    required this.formats,
    required this.onDetect,
    required this.errorBuilder,
  });

  final List<BarcodeFormat> formats;
  final ValueChanged<String> onDetect;
  final BarcodeReaderErrorBuilder errorBuilder;

  @override
  State<BarcodeReaderWidget> createState() => _BarcodeReaderWidgetState();
}

class _BarcodeReaderWidgetState extends State<BarcodeReaderWidget> {
  @override
  Widget build(BuildContext context) =>
      widget.errorBuilder(context, const BarcodeReaderError(permissionDenied: false));
}
