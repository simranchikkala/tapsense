import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tapsense/app/theme.dart';
import 'package:tapsense/services/app_notifications.dart';
import 'package:tapsense/services/debug_log.dart';
import 'package:tapsense/services/payment_apps.dart';
import 'package:tapsense/services/qr_parser.dart';
import 'package:tapsense/services/voice_drafts.dart';

// Pay first, log later:
//   scan QR → open the payment app (remembered one, or "Pay with…" chooser)
//   → a QR draft (merchant / amount from the QR) waits in the review queue
//   → after paying, the user confirms it from Home → drafts card.
// Bank apps can't receive the QR from TapSense, so the user scans it again
// in the bank app.

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final MobileScannerController _controller = MobileScannerController();
  bool _scanned = false;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_scanned) return;
    final barcode = capture.barcodes.firstOrNull;
    if (barcode?.rawValue == null) return;

    _scanned = true;
    await _controller.stop();

    final raw = barcode!.rawValue!;
    final result = QrParser.parse(raw);
    final merchant = result.merchantName ?? '';
    dlog('QR', 'scanned: ${merchant.isEmpty ? '(no merchant)' : merchant}'
        ' amount=${result.amount}');

    if (!mounted) return;

    // 1 — Pay first: open the bank / payment app
    final appLabel = await PaymentApps.openForPayment(context);

    if (appLabel == null) {
      // Chooser cancelled (or no app could be opened) → back to scanning
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No payment app opened. Scan again when ready.'),
      ));
      _scanned = false;
      await _controller.start();
      return;
    }

    // 2 — Log later: draft in the review queue
    final amount = result.amount == null
        ? null
        : double.tryParse(result.amount.toString())?.abs();
    await VoiceDrafts.instance.add(VoiceDraft(
      id: 'qr_${DateTime.now().millisecondsSinceEpoch}',
      recordedAt: DateTime.now(),
      kind: 'qr',
      merchant: merchant.isEmpty ? null : merchant,
      amount: amount,
      paymentMode: 'sgqr',
      appLabel: appLabel,
    ));

    // App is now in the background → this shows as a phone notification
    await AppNotifications.qrScanned(merchant, appLabel: appLabel);

    if (mounted) context.pop();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const double cutoutSize = 260;
    const double cornerRadius = 16;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text('Scan QR',
            style: TextStyle(color: kTextPrimary, fontWeight: FontWeight.w700)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: kTextPrimary),
          onPressed: () => context.pop(),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.flash_on, color: kTextPrimary),
            onPressed: () => _controller.toggleTorch(),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1 — Camera feed (full screen)
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),

          // 2 — Dim overlay with transparent cutout, drawn by CustomPainter.
          //     This is the only approach that reliably centres on Android.
          CustomPaint(
            painter: _ScanOverlayPainter(
              cutoutSize: cutoutSize,
              cornerRadius: cornerRadius,
              dimColor: Colors.black.withOpacity(0.55),
            ),
          ),

          // 3 — Accent border exactly on the cutout (same size/position)
          Center(
            child: Container(
              width: cutoutSize,
              height: cutoutSize,
              decoration: BoxDecoration(
                border: Border.all(color: kAccent, width: 2.5),
                borderRadius: BorderRadius.circular(cornerRadius),
              ),
            ),
          ),

          // 4 — Corner accents
          Center(
            child: SizedBox(
              width: cutoutSize,
              height: cutoutSize,
              child: Stack(children: [
                _Corner(top: 0,    left: 0),
                _Corner(top: 0,    right: 0),
                _Corner(bottom: 0, left: 0,  flipV: true),
                _Corner(bottom: 0, right: 0, flipV: true),
              ]),
            ),
          ),

          // 5 — Bottom instruction label
          Positioned(
            bottom: 60, left: 0, right: 0,
            child: Column(children: [
              const Text(
                'Scan to pay: your bank app opens next,\nthen confirm the spend in TapSense',
                style: TextStyle(color: kTextPrimary, fontSize: 14),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: kAccent.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: kAccent.withOpacity(0.5)),
                ),
                child: const Text(
                  'SGQR · PayNow · EMVCo',
                  style: TextStyle(color: kAccent, fontSize: 12),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

// ── Overlay painter ───────────────────────────────────────────────────────────
// Draws a semi-transparent rectangle over the full canvas, then punches
// a rounded-rect hole in the centre using BlendMode.clear.
// This works correctly on Android unlike the ColorFiltered/srcOut approach.
class _ScanOverlayPainter extends CustomPainter {
  final double cutoutSize;
  final double cornerRadius;
  final Color dimColor;

  const _ScanOverlayPainter({
    required this.cutoutSize,
    required this.cornerRadius,
    required this.dimColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Save layer so BlendMode.clear only affects this layer
    canvas.saveLayer(Offset.zero & size, Paint());

    // Fill everything with dim colour
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dimColor,
    );

    // Punch a hole at the exact centre
    final cutoutRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: size.center(Offset.zero),
        width: cutoutSize,
        height: cutoutSize,
      ),
      Radius.circular(cornerRadius),
    );
    canvas.drawRRect(
      cutoutRect,
      Paint()..blendMode = BlendMode.clear,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_ScanOverlayPainter old) =>
      old.cutoutSize != cutoutSize ||
      old.dimColor != dimColor ||
      old.cornerRadius != cornerRadius;
}

// ── Corner accent widget ──────────────────────────────────────────────────────
class _Corner extends StatelessWidget {
  final double? top, bottom, left, right;
  final bool flipV;

  const _Corner({
    this.top,
    this.bottom,
    this.left,
    this.right,
    this.flipV = false,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: top,
      bottom: bottom,
      left: left,
      right: right,
      child: Transform.scale(
        // Mirror horizontally for right-side corners
        scaleX: (right != null && left == null) ? -1 : 1,
        scaleY: flipV ? -1 : 1,
        alignment: Alignment.center,
        child: CustomPaint(
          size: const Size(26, 26),
          painter: _CornerPainter(),
        ),
      ),
    );
  }
}

class _CornerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = kAccent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path()
      ..moveTo(0, size.height * 0.55)
      ..lineTo(0, 0)
      ..lineTo(size.width * 0.55, 0);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_) => false;
}