/// Exact client-side mirror of Laravel's username rule:
/// required, 5–30 ASCII letters, digits, or underscores.
bool isValidRaven23Username(String value) =>
    RegExp(r'^[A-Za-z0-9_]{5,30}$').hasMatch(value);
