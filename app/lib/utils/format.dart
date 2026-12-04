const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Supabase timestamp → "Dec 3, 14:05:09" in local time. Unparseable text is
/// returned unchanged.
String formatTimestamp(String raw) {
  final t = DateTime.tryParse(raw)?.toLocal();
  if (t == null) return raw;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[t.month - 1]} ${t.day}, '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}
