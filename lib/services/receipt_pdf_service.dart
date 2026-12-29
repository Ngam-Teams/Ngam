import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show ByteData, Uint8List, rootBundle;
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:ngam/config/app_env_urls.dart';
import '../utils/file_saver/file_saver.dart';
import '../utils/ngam_ref.dart';
import '../utils/payment_method_formatter.dart';

/// Pure Dart Minimalist Fintech PDF Receipt Generator Service for Ngam Platform.
/// Produces 100% compliant, standard PDF 1.4 documents without any external native dependencies.
/// Fully compatible with Flutter Web (blob download) and Android/iOS/Desktop (native open/save).
class ReceiptPdfService {
  ReceiptPdfService._();

  // A4 Page Dimensions (points)
  static const double _pageW = 595.28;
  static const double _pageH = 841.89;
  static const double _margin = 44.0;
  static const double _contentW = _pageW - (_margin * 2); // 507.28
  static const double _rightX = _pageW - _margin; // 551.28

  static Uint8List? _cachedLogoJpeg;
  static int _cachedLogoWidth = 240;
  static int _cachedLogoHeight = 240;

  static Future<({Uint8List bytes, int width, int height})?> _loadNgamLogoJpeg() async {
    if (_cachedLogoJpeg != null) {
      return (
        bytes: _cachedLogoJpeg!,
        width: _cachedLogoWidth,
        height: _cachedLogoHeight,
      );
    }

    ByteData? bd;
    try {
      bd = await rootBundle.load('assets/app.png');
    } catch (_) {
      try {
        bd = await rootBundle.load('assets/splash.png');
      } catch (e) {
        debugPrint('[ReceiptPdfService] Failed to load Ngam logo asset: $e');
        return null;
      }
    }

    final Uint8List pngBytes = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);

    try {
      final ui.Codec codec = await ui.instantiateImageCodec(
        pngBytes,
        targetWidth: 240,
        targetHeight: 240,
      );
      final ui.FrameInfo frame = await codec.getNextFrame();
      codec.dispose();
      final int w = frame.image.width;
      final int h = frame.image.height;
      final ByteData? rgba = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();

      if (rgba != null) {
        final decoded = img.Image.fromBytes(
          width: w,
          height: h,
          bytes: rgba.buffer,
          bytesOffset: rgba.offsetInBytes,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
        final jpgBytes = img.encodeJpg(decoded, quality: 95);
        _cachedLogoJpeg = jpgBytes;
        _cachedLogoWidth = w;
        _cachedLogoHeight = h;
        return (bytes: jpgBytes, width: w, height: h);
      }
    } catch (e) {
      debugPrint('[ReceiptPdfService] ui codec logo decode fallback: $e');
    }

    try {
      final src = img.decodePng(pngBytes);
      if (src != null) {
        final resized = img.copyResize(
          src,
          width: 240,
          height: 240,
          interpolation: img.Interpolation.average,
        );
        final jpgBytes = img.encodeJpg(resized, quality: 95);
        _cachedLogoJpeg = jpgBytes;
        _cachedLogoWidth = resized.width;
        _cachedLogoHeight = resized.height;
        return (bytes: jpgBytes, width: resized.width, height: resized.height);
      }
    } catch (e) {
      debugPrint('[ReceiptPdfService] package:image fallback decode failed: $e');
    }

    return null;
  }

  /// Escapes special PDF characters and sanitizes text to Windows-1252 / Latin-1.
  static String _escapePdf(String? text) {
    if (text == null || text.isEmpty) return '';

    final clean = text
        .replaceAll('•', '-')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('‘', "'")
        .replaceAll('’', "'");

    final buffer = StringBuffer();
    for (int i = 0; i < clean.length; i++) {
      final code = clean.codeUnitAt(i);
      if (code <= 255) {
        final char = clean[i];
        if (char == '\\') {
          buffer.write(r'\\');
        } else if (char == '(') {
          buffer.write(r'\(');
        } else if (char == ')') {
          buffer.write(r'\)');
        } else {
          buffer.write(char);
        }
      } else {
        buffer.write('?');
      }
    }
    return buffer.toString();
  }

  /// Truncates string to a max length with ellipsis if needed.
  static String _truncate(String text, int maxLength) {
    if (text.length <= maxLength) return text;
    return '${text.substring(0, maxLength - 2)}..';
  }

  /// Estimates rendered width (in points) for Helvetica / Helvetica-Bold
  /// so right-aligned and centered text lines up cleanly.
  static double _estimateTextWidth(String text, double fontSize, {bool bold = false}) {
    double units = 0.0;
    for (int i = 0; i < text.length; i++) {
      final c = text[i];
      if (c == 'i' || c == 'l' || c == 'I' || c == '|' || c == '.' || c == ',' || c == ':' || c == ';' || c == '!' || c == "'") {
        units += 0.28;
      } else if (c == ' ' || c == '-' || c == '/' || c == '(' || c == ')') {
        units += 0.32;
      } else if (c == 'f' || c == 'j' || c == 'r' || c == 't') {
        units += 0.34;
      } else if (c == 'm' || c == 'w' || c == 'M' || c == 'W' || c == '@' || c == '%') {
        units += 0.82;
      } else if (c.codeUnitAt(0) >= 65 && c.codeUnitAt(0) <= 90) {
        units += 0.68; // Uppercase
      } else if (c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57) {
        units += 0.56; // Digits
      } else {
        units += 0.53; // Lowercase / other
      }
    }
    return units * fontSize * (bold ? 1.05 : 1.0);
  }

  static String _f(double v) => v.toStringAsFixed(2);

  /// Generates a PDF path for a rounded rectangle using cubic Bezier curves.
  static String _roundedRectPath(double x, double y, double w, double h, double r) {
    final radius = r.clamp(0.0, (w < h ? w : h) / 2.0);
    const k = 0.5522847498;
    final c = radius * k;
    final x1 = x + w;
    final y1 = y + h;
    return [
      '${_f(x + radius)} ${_f(y)} m',
      '${_f(x1 - radius)} ${_f(y)} l',
      '${_f(x1 - radius + c)} ${_f(y)} ${_f(x1)} ${_f(y + radius - c)} ${_f(x1)} ${_f(y + radius)} c',
      '${_f(x1)} ${_f(y1 - radius)} l',
      '${_f(x1)} ${_f(y1 - radius + c)} ${_f(x1 - radius + c)} ${_f(y1)} ${_f(x1 - radius)} ${_f(y1)} c',
      '${_f(x + radius)} ${_f(y1)} l',
      '${_f(x + radius - c)} ${_f(y1)} ${_f(x)} ${_f(y1 - radius + c)} ${_f(x)} ${_f(y1 - radius)} c',
      '${_f(x)} ${_f(y + radius)} l',
      '${_f(x)} ${_f(y + radius - c)} ${_f(x + radius - c)} ${_f(y)} ${_f(x + radius)} ${_f(y)} c',
      'h',
    ].join(' ');
  }

  static void _drawRoundedBox(
    List<String> commands, {
    required double x,
    required double y,
    required double w,
    required double h,
    double r = 8.0,
    String? fillRgb,
    String? strokeRgb,
    double strokeWidth = 0.75,
  }) {
    final path = _roundedRectPath(x, y, w, h, r);
    if (fillRgb != null && strokeRgb != null) {
      commands.add('$fillRgb rg $strokeRgb RG ${_f(strokeWidth)} w $path B');
    } else if (fillRgb != null) {
      commands.add('$fillRgb rg $path f');
    } else if (strokeRgb != null) {
      commands.add('$strokeRgb RG ${_f(strokeWidth)} w $path S');
    }
  }

  static void _drawText(
    List<String> commands,
    String text, {
    required double x,
    required double y,
    double size = 9.0,
    bool bold = false,
    String rgb = '0.059 0.090 0.165',
  }) {
    final font = bold ? '/F2' : '/F1';
    commands.add('BT $font ${_f(size)} Tf $rgb rg ${_f(x)} ${_f(y)} Td (${_escapePdf(text)}) Tj ET');
  }

  static void _drawTextRight(
    List<String> commands,
    String text, {
    required double rightX,
    required double y,
    double size = 9.0,
    bool bold = false,
    String rgb = '0.059 0.090 0.165',
  }) {
    final w = _estimateTextWidth(text, size, bold: bold);
    _drawText(commands, text, x: rightX - w, y: y, size: size, bold: bold, rgb: rgb);
  }

  static void _drawTextCenter(
    List<String> commands,
    String text, {
    required double centerX,
    required double y,
    double size = 9.0,
    bool bold = false,
    String rgb = '0.059 0.090 0.165',
  }) {
    final w = _estimateTextWidth(text, size, bold: bold);
    _drawText(commands, text, x: centerX - (w / 2.0), y: y, size: size, bold: bold, rgb: rgb);
  }

  /// Generates the raw PDF bytes for a Minimalist Fintech / Apple-style Ngam receipt.
  static Uint8List generateReceiptPdfBytes({
    required String orderId,
    required String shopName,
    String? shopPhone,
    String? shopAddress,
    String? customerName,
    String? customerPhone,
    DateTime? orderCreatedAt,
    DateTime? paymentTime,
    String? paymentMethod,
    String? paymentStatus,
    String? fulfillmentType,
    String? pickupTime,
    String? tableNumber,
    String? notes,
    List<Map<String, dynamic>> items = const [],
    double subtotal = 0.0,
    double shippingFee = 0.0,
    double tax = 0.0,
    double discount = 0.0,
    required double totalAmount,
    Uint8List? logoJpegBytes,
    int logoWidth = 240,
    int logoHeight = 240,
  }) {
    final currency = NumberFormat.currency(locale: 'ms_MY', symbol: 'RM ');
    final dateFormat = DateFormat('dd MMM yyyy, hh:mm a');

    final isBooking = NgamRef.isBookingReference(orderId);
    final displayRef = isBooking
        ? NgamRef.booking(orderId, orderCreatedAt)
        : NgamRef.order(orderId, createdAt: orderCreatedAt);
    final createdStr = orderCreatedAt != null ? dateFormat.format(orderCreatedAt) : dateFormat.format(DateTime.now());
    final isPaid = (paymentStatus?.toLowerCase() ?? 'paid') == 'paid';
    final payMethodStr = (paymentMethod == null || paymentMethod.trim().isEmpty)
        ? 'DuitNow QR / FPX'
        : PaymentMethodFormatter.format(paymentMethod);
    final paidTimeStr = paymentTime != null ? dateFormat.format(paymentTime) : (isPaid ? createdStr : '-');
    final bool hasLogo = logoJpegBytes != null && logoJpegBytes.isNotEmpty;

    // Palette (Minimalist Fintech: Clean White + Ngam Blue #2563EB + Slate)
    const cBlue = '0.145 0.388 0.922';       // #2563EB Ngam Blue
    const cInk = '0.059 0.090 0.165';        // #0F172A Deep Slate
    const cSlate = '0.278 0.333 0.412';      // #475569 Body Slate
    const cMuted = '0.392 0.455 0.545';      // #64748B Muted Label
    const cSubtleBg = '0.973 0.980 0.988';   // #F8FAFC Card Fill
    const cBorder = '0.886 0.910 0.941';     // #E2E8F0 Hairline Border
    const cWhite = '1 1 1';
    const cGreenBg = '0.925 0.992 0.961';    // #ECFDF5
    const cGreenBorder = '0.063 0.725 0.506';// #10B981
    const cGreenText = '0.020 0.471 0.341';  // #057857
    const cAmberBg = '1.0 0.984 0.922';      // #FFFBEB
    const cAmberBorder = '0.961 0.620 0.043';// #F59E0B
    const cAmberText = '0.706 0.325 0.035';  // #B45309

    final commands = <String>[];

    // ==========================================
    // 1. TOP NGAM BLUE ACCENT BAR (4pt)
    // ==========================================
    commands.add('$cBlue rg 0 ${_f(_pageH - 5)} ${_f(_pageW)} 5 re f');

    // ==========================================
    // 2. MINIMALIST HEADER (Clean White + Authentic Ngam Asset Logo)
    // ==========================================
    if (hasLogo) {
      final logoClip = _roundedRectPath(_margin, 762, 36, 36, 8);
      commands.add('q $logoClip W n 36.00 0 0 36.00 ${_f(_margin)} 762.00 cm /Im1 Do Q');
    } else {
      _drawRoundedBox(commands, x: _margin, y: 762, w: 36, h: 36, r: 8, fillRgb: cInk);
      _drawTextCenter(commands, 'Ngam', centerX: _margin + 18, y: 776.5, size: 9.5, bold: true, rgb: cWhite);
    }
    _drawText(commands, 'NGAM', x: _margin + 45, y: 781.5, size: 17, bold: true, rgb: cInk);
    _drawText(
      commands,
      isBooking ? 'OFFICIAL BOOKING RECEIPT  |  RESIT TEMPAHAN' : 'OFFICIAL E-RECEIPT  |  RESIT RASMI',
      x: _margin + 45,
      y: 768.5,
      size: 7.5,
      rgb: cMuted,
    );

    // Right: Status Pill Badge + Reference
    final statusLabel = isPaid ? 'PAID  /  DIBAYAR' : 'PAY AT COUNTER';
    final pillW = isPaid ? 112.0 : 108.0;
    _drawRoundedBox(
      commands,
      x: _rightX - pillW,
      y: 778,
      w: pillW,
      h: 20,
      r: 10,
      fillRgb: isPaid ? cGreenBg : cAmberBg,
      strokeRgb: isPaid ? cGreenBorder : cAmberBorder,
      strokeWidth: 0.8,
    );
    _drawTextCenter(
      commands,
      statusLabel,
      centerX: _rightX - (pillW / 2),
      y: 785,
      size: 7.8,
      bold: true,
      rgb: isPaid ? cGreenText : cAmberText,
    );
    _drawTextRight(commands, displayRef, rightX: _rightX, y: 763, size: 9.0, bold: true, rgb: cInk);

    // Subtle hairline separator under header
    commands.add('$cBorder RG 0.75 w ${_f(_margin)} 750 m ${_f(_rightX)} 750 l S');

    // ==========================================
    // 3. HERO AMOUNT SUMMARY CARD
    // ==========================================
    _drawRoundedBox(
      commands,
      x: _margin,
      y: 672,
      w: _contentW,
      h: 64,
      r: 10,
      fillRgb: cSubtleBg,
      strokeRgb: cBorder,
      strokeWidth: 0.75,
    );

    // Left: Total Paid / Due
    _drawText(
      commands,
      isPaid ? 'AMOUNT PAID  /  JUMLAH DIBAYAR' : 'TOTAL DUE  /  JUMLAH PERLU DIBAYAR',
      x: _margin + 18,
      y: 717,
      size: 7.5,
      bold: true,
      rgb: cMuted,
    );
    _drawText(
      commands,
      currency.format(totalAmount),
      x: _margin + 18,
      y: 689,
      size: 22.0,
      bold: true,
      rgb: cInk,
    );

    // Right: Payment Method & Date
    _drawTextRight(commands, 'PAYMENT METHOD', rightX: _rightX - 18, y: 717, size: 7.5, bold: true, rgb: cMuted);
    _drawTextRight(commands, _truncate(payMethodStr, 26), rightX: _rightX - 18, y: 702, size: 9.5, bold: true, rgb: cInk);
    _drawTextRight(commands, paidTimeStr, rightX: _rightX - 18, y: 687, size: 8.2, rgb: cSlate);

    // ==========================================
    // 4. TWO-COLUMN MERCHANT & ORDER METADATA
    // ==========================================
    const double metaTopY = 650;
    const double col2X = _margin + 270;

    // Left Column: Merchant
    _drawText(commands, 'MERCHANT  /  PENIAGA', x: _margin, y: metaTopY, size: 7.5, bold: true, rgb: cMuted);
    final displayShopName = _truncate(shopName.isNotEmpty ? shopName : 'Perniagaan Ngam', 36);
    _drawText(commands, displayShopName, x: _margin, y: metaTopY - 15, size: 10.5, bold: true, rgb: cInk);

    double leftY = metaTopY - 29;
    if (shopAddress != null && shopAddress.trim().isNotEmpty) {
      _drawText(commands, _truncate(shopAddress.trim(), 46), x: _margin, y: leftY, size: 8.3, rgb: cSlate);
      leftY -= 13;
    } else {
      _drawText(commands, 'Verified Ngam Merchant Partner', x: _margin, y: leftY, size: 8.3, rgb: cSlate);
      leftY -= 13;
    }
    if (shopPhone != null && shopPhone.trim().isNotEmpty) {
      _drawText(commands, 'Tel: ${shopPhone.trim()}', x: _margin, y: leftY, size: 8.3, rgb: cSlate);
    } else {
      _drawText(commands, 'Support: support@ngam.my', x: _margin, y: leftY, size: 8.3, rgb: cSlate);
    }

    // Right Column: Customer & Fulfillment Details
    _drawText(commands, 'ORDER DETAILS  /  BUTIRAN', x: col2X, y: metaTopY, size: 7.5, bold: true, rgb: cMuted);
    double rightY = metaTopY - 15;
    if (customerName != null && customerName.trim().isNotEmpty) {
      final phonePart = (customerPhone != null && customerPhone.trim().isNotEmpty) ? ' (${customerPhone.trim()})' : '';
      _drawText(commands, _truncate('${customerName.trim()}$phonePart', 38), x: col2X, y: rightY, size: 9.2, bold: true, rgb: cInk);
      rightY -= 14;
    }
    _drawText(commands, 'Date: $createdStr', x: col2X, y: rightY, size: 8.3, rgb: cSlate);
    rightY -= 13;

    final fulfill = (fulfillmentType != null && fulfillmentType.trim().isNotEmpty)
        ? fulfillmentType.trim()
        : (isBooking ? 'Booking / Tempahan' : 'Self-Pickup / Ambil Sendiri');
    final slotPart = (pickupTime != null && pickupTime.trim().isNotEmpty) ? ' - ${pickupTime.trim()}' : '';
    final tablePart = (tableNumber != null && tableNumber.trim().isNotEmpty) ? ' (Table ${tableNumber.trim()})' : '';
    _drawText(commands, _truncate('$fulfill$slotPart$tablePart', 42), x: col2X, y: rightY, size: 8.3, rgb: cBlue);

    // ==========================================
    // 5. ITEMIZED TABLE (Stripe / Apple Style)
    // ==========================================
    double y = 574;
    _drawRoundedBox(
      commands,
      x: _margin,
      y: y,
      w: _contentW,
      h: 24,
      r: 6,
      fillRgb: cSubtleBg,
    );

    const double colQtyRight = _margin + 320;
    const double colUnitRight = _margin + 412;
    const double colAmtRight = _rightX - 10;

    _drawText(commands, 'DESCRIPTION  /  PERIHAL', x: _margin + 10, y: y + 8.5, size: 7.5, bold: true, rgb: cMuted);
    _drawTextRight(commands, 'QTY', rightX: colQtyRight, y: y + 8.5, size: 7.5, bold: true, rgb: cMuted);
    _drawTextRight(commands, 'UNIT PRICE', rightX: colUnitRight, y: y + 8.5, size: 7.5, bold: true, rgb: cMuted);
    _drawTextRight(commands, 'AMOUNT', rightX: colAmtRight, y: y + 8.5, size: 7.5, bold: true, rgb: cMuted);

    y -= 6;

    final displayItems = items.isNotEmpty
        ? items
        : [
            {
              'name': notes?.isNotEmpty == true
                  ? notes!
                  : (isBooking ? 'Tempahan Servis' : 'Pesanan Kedai'),
              'qty': 1,
              'unit_price': totalAmount,
              'price': totalAmount,
            }
          ];

    for (int i = 0; i < displayItems.length; i++) {
      final it = displayItems[i];
      final rawName = it['name'] ?? it['product_name'] ?? it['title'] ?? 'Item';
      final name = _truncate(rawName.toString(), 44);
      final qtyInt = int.tryParse((it['qty'] ?? it['quantity'] ?? 1).toString()) ?? 1;
      final unitPrice = (it['unit_price'] as num?)?.toDouble() ??
          (((it['price'] ?? it['subtotal'] as num?)?.toDouble() ?? 0.0) / (qtyInt > 0 ? qtyInt : 1));
      final lineTotal = (it['price'] ?? it['subtotal'] as num?)?.toDouble() ?? (unitPrice * qtyInt);

      y -= 18;
      _drawText(commands, name, x: _margin + 10, y: y, size: 9.2, bold: true, rgb: cInk);
      _drawTextRight(commands, '${qtyInt}x', rightX: colQtyRight, y: y, size: 9.0, rgb: cSlate);
      _drawTextRight(commands, currency.format(unitPrice), rightX: colUnitRight, y: y, size: 9.0, rgb: cSlate);
      _drawTextRight(commands, currency.format(lineTotal), rightX: colAmtRight, y: y, size: 9.2, bold: true, rgb: cInk);

      y -= 10;
      commands.add('$cBorder RG 0.5 w ${_f(_margin)} ${_f(y)} m ${_f(_rightX)} ${_f(y)} l S');
    }

    // ==========================================
    // 6. RIGHT-ALIGNED TOTALS BREAKDOWN
    // ==========================================
    y -= 20;
    const double sumLabelX = _margin + 280;

    final calcSubtotal = subtotal > 0 ? subtotal : totalAmount;
    _drawText(commands, 'Subtotal / Jumlah Kecil', x: sumLabelX, y: y, size: 8.8, rgb: cSlate);
    _drawTextRight(commands, currency.format(calcSubtotal), rightX: colAmtRight, y: y, size: 9.0, rgb: cInk);
    y -= 17;

    if (shippingFee > 0) {
      _drawText(commands, 'Delivery / Penghantaran', x: sumLabelX, y: y, size: 8.8, rgb: cSlate);
      _drawTextRight(commands, currency.format(shippingFee), rightX: colAmtRight, y: y, size: 9.0, rgb: cInk);
      y -= 17;
    }

    if (discount > 0) {
      _drawText(commands, 'Discount / Baucar', x: sumLabelX, y: y, size: 8.8, rgb: cGreenText);
      _drawTextRight(commands, '- ${currency.format(discount)}', rightX: colAmtRight, y: y, size: 9.0, bold: true, rgb: cGreenText);
      y -= 17;
    }

    if (tax > 0) {
      _drawText(commands, 'Tax & Service / Cukai', x: sumLabelX, y: y, size: 8.8, rgb: cSlate);
      _drawTextRight(commands, currency.format(tax), rightX: colAmtRight, y: y, size: 9.0, rgb: cInk);
      y -= 17;
    }

    // Total Divider & Highlight Row
    y -= 2;
    commands.add('$cInk RG 1.0 w ${_f(sumLabelX)} ${_f(y + 10)} m ${_f(_rightX)} ${_f(y + 10)} l S');
    y -= 8;
    _drawText(commands, 'TOTAL / JUMLAH', x: sumLabelX, y: y, size: 10.5, bold: true, rgb: cInk);
    _drawTextRight(commands, currency.format(totalAmount), rightX: colAmtRight, y: y, size: 13.0, bold: true, rgb: cBlue);
    y -= 26;

    // ==========================================
    // 7. CUSTOMER NOTE CALLOUT (if present)
    // ==========================================
    if (notes != null && notes.trim().isNotEmpty) {
      final cleanNote = notes.replaceAll(RegExp(r'\[.*?\]'), '').trim();
      if (cleanNote.isNotEmpty && y > 110) {
        _drawRoundedBox(
          commands,
          x: _margin,
          y: y - 22,
          w: _contentW,
          h: 28,
          r: 6,
          fillRgb: cSubtleBg,
          strokeRgb: cBorder,
          strokeWidth: 0.6,
        );
        // Left Ngam Blue accent strip inside note box
        commands.add('$cBlue rg ${_f(_margin)} ${_f(y - 22)} 3 28 re f');
        _drawText(
          commands,
          'Note: ${_truncate(cleanNote, 74)}',
          x: _margin + 12,
          y: y - 11,
          size: 8.3,
          rgb: cSlate,
        );
      }
    }

    // ==========================================
    // 8. MINIMALIST FOOTER
    // ==========================================
    commands.add('$cBorder RG 0.75 w ${_f(_margin)} 76 m ${_f(_rightX)} 76 l S');
    _drawTextCenter(
      commands,
      'Thank you for choosing Ngam  |  Terima kasih kerana menggunakan Ngam',
      centerX: _pageW / 2,
      y: 57,
      size: 8.5,
      bold: true,
      rgb: cInk,
    );
    _drawTextCenter(
      commands,
      'Digitally generated official receipt - valid without signature  |  ${AppEnvUrls.customerHost}',
      centerX: _pageW / 2,
      y: 43,
      size: 7.5,
      rgb: cMuted,
    );

    // Build PDF Document Body
    final contentStream = utf8.encode(commands.join('\n'));
    final objs = <List<int>>[];

    final resources = hasLogo
        ? '<< /Font << /F1 4 0 R /F2 5 0 R >> /XObject << /Im1 7 0 R >> >>'
        : '<< /Font << /F1 4 0 R /F2 5 0 R >> >>';

    objs.add(utf8.encode('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'));
    objs.add(utf8.encode('2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n'));
    objs.add(utf8.encode('3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Resources $resources /Contents 6 0 R >>\nendobj\n'));
    objs.add(utf8.encode('4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>\nendobj\n'));
    objs.add(utf8.encode('5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>\nendobj\n'));

    final streamHeader = utf8.encode('6 0 obj\n<< /Length ${contentStream.length} >>\nstream\n');
    final streamFooter = utf8.encode('\nendstream\nendobj\n');
    objs.add([...streamHeader, ...contentStream, ...streamFooter]);

    if (hasLogo) {
      final imgHeader = utf8.encode(
        '7 0 obj\n<< /Type /XObject /Subtype /Image /Width $logoWidth /Height $logoHeight '
        '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${logoJpegBytes.length} >>\nstream\n',
      );
      final imgFooter = utf8.encode('\nendstream\nendobj\n');
      objs.add([...imgHeader, ...logoJpegBytes, ...imgFooter]);
    }

    final header = utf8.encode('%PDF-1.4\n%\xe2\xe3\xcf\xd3\n');
    final out = <int>[...header];
    final offsets = <int>[0];
    int currentOffset = header.length;

    for (final obj in objs) {
      offsets.add(currentOffset);
      out.addAll(obj);
      currentOffset += obj.length;
    }

    final xrefOffset = currentOffset;
    final xrefBuffer = StringBuffer();
    xrefBuffer.write('xref\n0 ${objs.length + 1}\n0000000000 65535 f \n');
    for (int i = 1; i < offsets.length; i++) {
      xrefBuffer.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
    }
    xrefBuffer.write('trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF\n');
    out.addAll(utf8.encode(xrefBuffer.toString()));

    return Uint8List.fromList(out);
  }

  /// Downloads or saves the generated PDF receipt.
  /// Works smoothly on Flutter Web, Android, iOS, Windows, macOS, Linux.
  static Future<String?> downloadReceiptPdf({
    required String orderId,
    required String shopName,
    String? shopPhone,
    String? shopAddress,
    String? customerName,
    String? customerPhone,
    DateTime? orderCreatedAt,
    DateTime? paymentTime,
    String? paymentMethod,
    String? paymentStatus,
    String? fulfillmentType,
    String? pickupTime,
    String? tableNumber,
    String? notes,
    List<Map<String, dynamic>> items = const [],
    double subtotal = 0.0,
    double shippingFee = 0.0,
    double tax = 0.0,
    double discount = 0.0,
    required double totalAmount,
  }) async {
    final logo = await _loadNgamLogoJpeg();
    final pdfBytes = generateReceiptPdfBytes(
      orderId: orderId,
      shopName: shopName,
      shopPhone: shopPhone,
      shopAddress: shopAddress,
      customerName: customerName,
      customerPhone: customerPhone,
      orderCreatedAt: orderCreatedAt,
      paymentTime: paymentTime,
      paymentMethod: paymentMethod,
      paymentStatus: paymentStatus,
      fulfillmentType: fulfillmentType,
      pickupTime: pickupTime,
      tableNumber: tableNumber,
      notes: notes,
      items: items,
      subtotal: subtotal,
      shippingFee: shippingFee,
      tax: tax,
      discount: discount,
      totalAmount: totalAmount,
      logoJpegBytes: logo?.bytes,
      logoWidth: logo?.width ?? 240,
      logoHeight: logo?.height ?? 240,
    );

    final shortId = NgamRef.isBookingReference(orderId)
        ? NgamRef.booking(orderId, orderCreatedAt)
        : NgamRef.order(orderId, createdAt: orderCreatedAt);
    final fileName = 'Resit_Ngam_$shortId.pdf';

    return await saveAndDownloadFile(
      bytes: pdfBytes,
      fileName: fileName,
      mimeType: 'application/pdf',
    );
  }
}
