// Receipt line-item parsing for the on-device Mirage vision flow.
//
// Mirage returns raw text lines read from the image (see
// ModelManager.extractReceipt). This module turns those lines into a
// structured, user-reviewable result: a merchant guess, a total, a category
// and a list of line items with names and prices the user can tick/untick
// before anything is written to the ledger.

class ReceiptItem {
  const ReceiptItem({required this.name, required this.price, this.selected = true});

  final String name;
  final double price;
  final bool selected;

  ReceiptItem copyWith({String? name, double? price, bool? selected}) =>
      ReceiptItem(
        name: name ?? this.name,
        price: price ?? this.price,
        selected: selected ?? this.selected,
      );
}

class ReceiptScan {
  const ReceiptScan({
    required this.rawText,
    required this.lines,
    this.merchant,
    this.total,
    this.date,
    this.category,
    this.items = const [],
  });

  final String rawText;
  final List<String> lines;
  final String? merchant;
  final double? total;
  final String? date;
  final String? category;
  final List<ReceiptItem> items;
}

const _totalWords = [
  'total', 'subtotal', 'sub total', 'amount due', 'balance due', 'grand total',
  'vat', 'tax', 'gst', 'cash', 'change', 'tendered', 'visa', 'mastercard',
  'card', 'cashier', 'receipt', 'thank', 'tel', 'phone', 'date', 'time',
];

final _priceRe = RegExp(r'(?:\$|BZ\$?)?\s*(\d[\d,]*(?:\.\d{2})?)\s*$');
final _dateRe = RegExp(
    r'\b(\d{1,2}[/\-.]\d{1,2}[/\-.]\d{2,4}|\d{4}[/\-.]\d{1,2}[/\-.]\d{1,2})\b');

/// Heuristic parse of Mirage's text lines into an editable [ReceiptScan].
/// Pure function: no I/O, no model calls (testable).
ReceiptScan parseReceiptLines(List<String> rawLines, {String rawText = ''}) {
  final lines = rawLines
      .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((l) => l.isNotEmpty)
      .toList();

  double? total;
  String? date;
  String? merchant;
  bool _totalWasGrand = false;
  final items = <ReceiptItem>[];

  for (final line in lines) {
    final lower = line.toLowerCase();
    if (date == null) {
      final dm = _dateRe.firstMatch(line);
      if (dm != null) date = dm.group(1);
    }
    final pm = _priceRe.firstMatch(line);
    final price = pm == null
        ? null
        : double.tryParse(pm.group(1)!.replaceAll(',', ''));

    final isTotalLine = _totalWords.any((w) => lower.contains(w));

    if (isTotalLine) {
      final isGrand =
          lower.contains('total') && !lower.contains('subtotal') && !lower.contains('sub total');
      if (price != null && isGrand) {
        // A later "TOTAL" line beats an earlier tax/cash line.
        if (total == null || !_totalWasGrand) {
          total = price;
          _totalWasGrand = true;
        }
      } else if (price != null && total == null && !_totalWasGrand) {
        // Remember a tax/subtotal amount only as a last resort.
        total = price;
      }
      continue;
    }

    if (price != null && price > 0) {
      // Strip the trailing price from the name.
      var name = line.substring(0, pm?.start ?? line.length).trim();
      name = name.replaceAll(RegExp(r'^[\-\*\u2022\d.)]+\s*'), '').trim();
      items.add(ReceiptItem(
        name: name.isEmpty ? 'Item' : name,
        price: price,
      ));
    } else if (merchant == null &&
        line.length >= 3 &&
        line.length <= 40 &&
        line.toUpperCase() == line &&
        !line.contains(RegExp(r'\d'))) {
      merchant = line
          .split(' ')
          .map((w) => w.isEmpty ? w : '${w[0]}${w.substring(1).toLowerCase()}')
          .join(' ');
    }
  }

  total ??= items.fold<double>(0, (s, it) => s + it.price);

  return ReceiptScan(
    rawText: rawText,
    lines: lines,
    merchant: merchant,
    total: total,
    date: date,
    items: items,
  );
}

/// Guesses a spending category from the receipt text (best-effort).
String guessReceiptCategory(Iterable<String> lines) {
  final text = lines.join(' ').toLowerCase();
  bool has(List<String> words) => words.any(text.contains);
  if (has(['grocery', 'grocer', 'supermarket', 'market', 'produce', 'bakery'])) {
    return 'groceries';
  }
  if (has(['restaurant', 'cafe', 'café', 'coffee', 'bar ', 'grill', 'pizza',
      'burger', 'kitchen', 'eatery', 'food'])) {
    return 'food';
  }
  if (has(['pharmacy', 'clinic', 'hospital', 'medical', 'dental', 'health'])) {
    return 'health';
  }
  if (has(['bus', 'taxi', 'fuel', 'gas station', 'petrol', 'parking', 'toll'])) {
    return 'transport';
  }
  if (has(['electric', 'water', 'utility', 'internet', 'phone bill', 'bill'])) {
    return 'bills';
  }
  if (has(['store', 'shop', 'mall', 'boutique', 'mart', 'outlet'])) {
    return 'shopping';
  }
  return 'other';
}
