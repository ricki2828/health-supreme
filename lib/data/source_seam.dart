// Where a trend's days change source: a night the band measured next to a night
// another vendor's export supplied. Pure Dart, no database.
library;

/// The first day of every run that has a different source from the run before
/// it, over the day labels [dates] that have a reading. Dates need not be
/// sorted. A series of one source has none.
List<String> sourceBreakDays(Iterable<String> dates, Set<String> imported) =>
    const [];

/// The [dates] that are imported, oldest first.
List<String> importedDaysOf(Iterable<String> dates, Set<String> imported) =>
    const [];
