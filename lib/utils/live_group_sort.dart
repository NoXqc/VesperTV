import 'name_order.dart';

/// Display-only sorting. Stored group and channel orders are never changed.
enum LiveGroupSort { provider, aToZ, zToA }

extension LiveGroupOrdering on LiveGroupSort {
  List<T> sorted<T>(Iterable<T> items, String Function(T) title) =>
      this == LiveGroupSort.provider
          ? items.toList()
          : sortedByName(items, title, descending: this == LiveGroupSort.zToA);
}
