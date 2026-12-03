import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../services/auth_errors.dart';
import '../services/supabase_service.dart';
import '../theme/cyber.dart';
import '../widgets/cyber_background.dart';
import '../widgets/hud_widgets.dart';
import 'dashboard_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _supabase = SupabaseService();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;
  bool _hidePassword = true;
  String? _error;

  Future<void> _signIn() async {
    if (_loading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _supabase.signIn(email, password);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = describeSignInError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const subtitle = 'Sign in to manage the door lock, users and alerts.';
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: CyberBackground()),
          const Positioned(
            left: 0,
            right: 0,
            bottom: 20,
            child: HudTicker(
              text: '  SYS.ONLINE  //  RFID  //  KEYPAD_PIN  //  '
                  'REMOTE_UNLOCK  //  FIRE_SAFETY  //  AUTO_RELOCK  //',
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 90),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: HudCard(
                    glow: true,
                    padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
                    child: AutofillGroup(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Row(
                            children: [
                              HudIconBox(icon: Icons.lock_rounded, size: 52),
                              Spacer(),
                              HudTag('Admin only'),
                            ],
                          ),
                          const SizedBox(height: 22),
                          GlitchText('SMART\nACCESS\nCONTROL',
                              style: text.displaySmall),
                          const SizedBox(height: 14),
                          Text.rich(
                            const TextSpan(children: [
                              TextSpan(
                                text: '> ',
                                style: TextStyle(color: Cyber.green),
                              ),
                              TextSpan(text: subtitle),
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: BlinkingCursor(),
                              ),
                            ]),
                            semanticsLabel: subtitle,
                            style: text.bodyMedium,
                          ),
                          const SizedBox(height: 20),
                          if (!AppConfig.isSupabaseConfigured) ...[
                            const HudNotice(
                              color: Cyber.yellow,
                              icon: Icons.settings_outlined,
                              message: 'Supabase is not configured. Start the '
                                  'app with --dart-define-from-file=env.json.',
                            ),
                            const SizedBox(height: 16),
                          ],
                          if (_error != null) ...[
                            HudNotice(message: _error!),
                            const SizedBox(height: 16),
                          ],
                          TextField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.email],
                            decoration: const InputDecoration(
                              labelText: 'Admin email',
                              prefixIcon: Icon(Icons.alternate_email_rounded),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _passwordController,
                            obscureText: _hidePassword,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [AutofillHints.password],
                            onSubmitted: (_) => _signIn(),
                            decoration: InputDecoration(
                              labelText: 'Password',
                              prefixIcon: const Icon(Icons.key_rounded),
                              suffixIcon: IconButton(
                                tooltip: _hidePassword
                                    ? 'Show password'
                                    : 'Hide password',
                                icon: Icon(_hidePassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined),
                                onPressed: () => setState(
                                    () => _hidePassword = !_hidePassword),
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),
                          NeonButton(
                            label: 'Sign in',
                            icon: Icons.login_rounded,
                            expand: true,
                            loading: _loading,
                            onPressed:
                                AppConfig.isSupabaseConfigured ? _signIn : null,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Admin accounts are added in Supabase › '
                            'Authentication › Users.',
                            textAlign: TextAlign.center,
                            style: text.bodySmall
                                ?.copyWith(color: Cyber.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
