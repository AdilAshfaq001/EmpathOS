/// Where the EmpathOS API runs.
///
/// On a tablet plugged in by USB, `adb reverse tcp:8000 tcp:8000` makes the
/// tablet's localhost reach the laptop, so the default works for debug runs.
/// The emulator uses http://10.0.2.2:8000. Release builds pass an https URL:
///   flutter run --dart-define=API_URL=https://api.example.com
const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://localhost:8000');

/// The join window when config/app doesn't say otherwise (section 3.12).
const defaultJoinWindowMin = 10;
