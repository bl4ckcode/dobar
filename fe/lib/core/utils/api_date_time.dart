/// Parsing for timestamps sent by the Dobar backend.
///
/// The backend stores naive UTC datetimes and serializes most of them without
/// an offset (`2026-12-14T14:37:02.123456`). `DateTime.parse` reads such a
/// string as *local* time, which shifts every order timestamp by the device's
/// UTC offset (-3h in Brazil: a 7-minute-old order showed as "-165m ago").
/// These helpers read offset-less values as UTC and return local time.
library;

final RegExp _hasOffset = RegExp(
  r'(Z|[+-]\d{2}:?\d{2})$',
  caseSensitive: false,
);

/// Parses [value] as a backend timestamp, or returns null when it is missing
/// or malformed.
DateTime? tryParseApiDateTime(Object? value) {
  if (value is! String) return null;
  final raw = value.trim();
  if (raw.isEmpty) return null;
  // Date-only values have no time zone to apply.
  final isDateOnly = !raw.contains('T') && !raw.contains(' ');
  final normalized = isDateOnly || _hasOffset.hasMatch(raw) ? raw : '${raw}Z';
  return DateTime.tryParse(normalized)?.toLocal();
}

/// Like [tryParseApiDateTime], but throws a [FormatException] for invalid input.
DateTime parseApiDateTime(Object? value) {
  final parsed = tryParseApiDateTime(value);
  if (parsed == null) {
    throw FormatException('Invalid API timestamp', value);
  }
  return parsed;
}
