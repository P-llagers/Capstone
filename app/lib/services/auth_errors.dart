import 'package:supabase_flutter/supabase_flutter.dart';

/// Turns a sign-in failure into a sentence an admin can act on, instead of
/// the raw exception text.
String describeSignInError(Object error) {
  if (error is AuthRetryableFetchException) {
    return "Can't reach Supabase. Check the internet connection, and that the "
        'app was started with --dart-define-from-file=env.json.';
  }
  if (error is AuthException) {
    switch (error.code) {
      case 'invalid_credentials':
        return 'Wrong email or password.';
      case 'email_not_confirmed':
        return 'This email is not confirmed yet. Confirm the user in '
            'Supabase › Authentication › Users.';
    }
    return error.message;
  }
  return error.toString();
}
