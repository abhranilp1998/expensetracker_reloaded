/// Stable storage identifiers. Presentation and financial direction are separate.
enum TransactionCategory {
  other('Other'),
  food('Food & dining'),
  groceries('Groceries'),
  shopping('Shopping'),
  transport('Transport'),
  bills('Bills & utilities'),
  health('Health'),
  entertainment('Entertainment');

  const TransactionCategory(this.label);
  final String label;

  static TransactionCategory fromId(String? id) =>
      values.firstWhere((value) => value.name == id, orElse: () => other);
}

class CategoryMatch {
  const CategoryMatch(this.category, this.origin);
  final TransactionCategory category;
  // 'user', 'rule', 'recognized' or 'fallback'.
  final String origin;
}

/// Exact merchant keys only: never learns a category for an entire bank sender
/// or SMS template (one template can describe many unrelated merchants).
String merchantCategoryKey(String? merchant) => (merchant ?? '')
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true), ' ')
    .trim();

/// Conservative, local suggestions. Unknown or ambiguous merchants stay Other.
/// Only extracted merchant text (or a manual entry's note) is inspected, never
/// the entire SMS, which may contain unrelated promotions or bank boilerplate.
CategoryMatch recognizeCategory({
  String? merchant,
  String? manualNote,
  TransactionCategory? override,
  Map<String, String> merchantRules = const {},
}) {
  if (override != null) return CategoryMatch(override, 'user');
  final key = merchantCategoryKey(merchant);
  final rule = key.isEmpty ? null : merchantRules[key];
  if (rule != null && TransactionCategory.values.any((c) => c.name == rule)) {
    return CategoryMatch(TransactionCategory.fromId(rule), 'rule');
  }
  final text = key.isNotEmpty ? key : merchantCategoryKey(manualNote);
  final matches = <TransactionCategory>{};
  for (final entry in _patterns.entries) {
    if (entry.value.hasMatch(text)) matches.add(entry.key);
  }
  // Instamart is a grocery brand inside Swiggy, not an ambiguous food match.
  if (RegExp(r'\binstamart\b').hasMatch(text)) {
    matches.remove(TransactionCategory.food);
  }
  return matches.length == 1
      ? CategoryMatch(matches.single, 'recognized')
      : const CategoryMatch(TransactionCategory.other, 'fallback');
}

final _patterns = <TransactionCategory, RegExp>{
  TransactionCategory.food: RegExp(
    r'\b(swiggy|zomato|restaurant|cafe|cafeteria|starbucks|dominos|mcdonalds|kfc)\b',
  ),
  TransactionCategory.groceries: RegExp(
    r'\b(grocery|groceries|supermarket|bigbasket|blinkit|zepto|instamart|dmart)\b',
  ),
  TransactionCategory.shopping: RegExp(
    r'\b(amazon|flipkart|myntra|ajio|meesho|ikea)\b',
  ),
  TransactionCategory.transport: RegExp(
    r'\b(uber|ola|rapido|irctc|metro|petrol|fuel|parking|toll|fastag)\b',
  ),
  TransactionCategory.bills: RegExp(
    r'\b(electricity|broadband|airtel|jio|vodafone|bsnl|utility|utilities|recharge)\b',
  ),
  TransactionCategory.health: RegExp(
    r'\b(pharmacy|hospital|clinic|diagnostics|netmeds|pharmeasy|1mg)\b',
  ),
  TransactionCategory.entertainment: RegExp(
    r'\b(netflix|spotify|hotstar|bookmyshow|cinema|pvr|inox)\b',
  ),
};
