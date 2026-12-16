import 'package:flutter/material.dart';

import '../domain/categories/transaction_category.dart';

/// Shared category accents for cards, charts and Android notification details.
/// Light foregrounds are deliberately darker than their dark-theme partners.
abstract final class TransactionPalette {
  static Color accent(
    TransactionCategory category,
    Brightness brightness, {
    bool needsReview = false,
  }) {
    final dark = brightness == Brightness.dark;
    if (needsReview) {
      return dark ? const Color(0xFFFFD166) : const Color(0xFF805600);
    }
    return switch (category) {
      TransactionCategory.food =>
        dark ? const Color(0xFFFFB870) : const Color(0xFF964600),
      TransactionCategory.groceries =>
        dark ? const Color(0xFF92D79A) : const Color(0xFF276334),
      TransactionCategory.shopping =>
        dark ? const Color(0xFFD6B6FF) : const Color(0xFF704098),
      TransactionCategory.transport =>
        dark ? const Color(0xFF99C9FF) : const Color(0xFF265C98),
      TransactionCategory.bills =>
        dark ? const Color(0xFF7DD7E4) : const Color(0xFF096674),
      TransactionCategory.health =>
        dark ? const Color(0xFFFFAEC8) : const Color(0xFF9B365B),
      TransactionCategory.entertainment =>
        dark ? const Color(0xFFC2BEFF) : const Color(0xFF56508E),
      TransactionCategory.other =>
        dark ? const Color(0xFFBCC7D6) : const Color(0xFF475569),
    };
  }

  static Color direction(String type, Brightness brightness) => type == 'credit'
      ? (brightness == Brightness.dark
            ? const Color(0xFF80DEB5)
            : const Color(0xFF166447))
      : (brightness == Brightness.dark
            ? const Color(0xFFFFADA6)
            : const Color(0xFF9F3430));

  static IconData icon(TransactionCategory category) => switch (category) {
    TransactionCategory.food => Icons.restaurant_outlined,
    TransactionCategory.groceries => Icons.local_grocery_store_outlined,
    TransactionCategory.shopping => Icons.shopping_bag_outlined,
    TransactionCategory.transport => Icons.directions_transit_outlined,
    TransactionCategory.bills => Icons.receipt_long_outlined,
    TransactionCategory.health => Icons.local_hospital_outlined,
    TransactionCategory.entertainment => Icons.movie_outlined,
    TransactionCategory.other => Icons.category_outlined,
  };
}
