class InputValidator {
/// Sanitize user text input: remove control characters, null bytes,
/// trim whitespace, and enforce a maximum length.
static String sanitizeInput(String? input, {int maxLength = 100}) {
if (input == null) return '';
// Remove non-printable characters (ASCII control chars except newline/tab)
final cleaned = input.replaceAll(
RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'),
'',
);
// Remove any null byte or zero-width characters (Unicode)
final noZeroWidth =
cleaned.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), '');
// Trim and limit length
final trimmed = noZeroWidth.trim();
return trimmed.length > maxLength
? trimmed.substring(0, maxLength)
: trimmed;
}

/// Validate if a string is a safe, absolute HTTP(S) URL.
static bool isValidUrl(String? url) {
if (url == null || url.isEmpty) return false;
final uri = Uri.tryParse(url);
if (uri == null) return false;
// Must have scheme and host, and only http/https
if (uri.scheme != 'http' && uri.scheme != 'https') return false;
if (uri.host.isEmpty) return false;
// Block common malicious patterns (local file, IP, etc.)
final host = uri.host.toLowerCase();
if (host == 'localhost' || host == '127.0.0.1' || host == '0.0.0.0') {
return false;
}
// Block internal IP ranges (192.168., 10., 172.16-31.)
if (RegExp(r'^(10.|192.168.|172.(1[6-9]|2\d|3[01]).)')
.hasMatch(host)) {
return false;
}
// Block file:// or data: URIs
if (uri.isScheme('file') || uri.isScheme('data')) return false;
return true;
}

/// Sanitize a string for use as a Hive box key (limit length, no special chars).
static String sanitizeCacheKey(String? input) {
final sanitized = sanitizeInput(input, maxLength: 64);
if (sanitized.isEmpty) return '*empty*';
// Replace non-alphanumeric characters except underscore/hyphen/dot/space
return sanitized.replaceAll(RegExp(r'[^a-zA-Z0-9_. -]'), '');
}
}
