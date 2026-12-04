import 'dart:async';
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
import '../services/mqtt_service.dart';
import '../services/supabase_service.dart';
import '../theme/cyber.dart';
import '../widgets/cyber_background.dart';
import '../widgets/hud_widgets.dart';

class AddUserScreen extends StatefulWidget {
  final SupabaseService supabase;
  final MqttService mqtt;

  const AddUserScreen({
    super.key,
    required this.supabase,
    required this.mqtt,
  });

  @override
  State<AddUserScreen> createState() => _AddUserScreenState();
}

class _AddUserScreenState extends State<AddUserScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _pinController = TextEditingController();
  final _uidController = TextEditingController();

  StreamSubscription<MqttEvent>? _enrollSub;
  Timer? _enrollTimeout;
  bool _saving = false;
  bool _waitingForTap = false;

  // The ESP32 waits 30 s; allow a little extra in case its TIMEOUT reply is lost
  // (e.g. the ESP32 is offline and never replies at all).
  static const _enrollWait = Duration(seconds: 35);

  @override
  void initState() {
    super.initState();
    _enrollSub = widget.mqtt.events
        .where((e) => e.topic == AppConfig.enrollResultTopic)
        .listen((event) {
      if (!mounted || !_waitingForTap) return;
      final status = event.payload['status']?.toString();
      final uid = event.payload['uid']?.toString();
      if (status == 'CAPTURED' && uid != null && uid.isNotEmpty) {
        _stopWaiting();
        _uidController.text = normalizeUid(uid);
      } else if (status == 'TIMEOUT') {
        _stopWaiting(message: 'No card tapped within 30 s. Try again.');
      }
    });
  }

  void _stopWaiting({String? message}) {
    _enrollTimeout?.cancel();
    if (!mounted) return;
    setState(() => _waitingForTap = false);
    if (message != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _scanRfidCard() {
    try {
      setState(() => _waitingForTap = true);
      widget.mqtt.sendCommand(
        'enroll',
        actor: widget.supabase.currentUser?.email,
      );
      _enrollTimeout?.cancel();
      _enrollTimeout = Timer(_enrollWait, () {
        _stopWaiting(message: 'No reply from the door lock. Is it online?');
      });
    } catch (e) {
      _stopWaiting(message: 'Could not start enrollment: $e');
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final updatedUsers = await widget.supabase.addUser(
        name: _nameController.text.trim(),
        pin: _pinController.text.trim(),
        rfidUid: normalizeUid(_uidController.text),
      );
      if (widget.mqtt.isConnected) {
        widget.mqtt.publishAllowedUsers(updatedUsers);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save user: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _enrollSub?.cancel();
    _enrollTimeout?.cancel();
    _nameController.dispose();
    _pinController.dispose();
    _uidController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('ADD USER')),
      body: Stack(
        children: [
          const Positioned.fill(child: CyberBackground(rain: false)),
          Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: HudCard(
                  glow: true,
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const HudIconBox(
                              icon: Icons.badge_outlined,
                              color: Cyber.magenta,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                'NEW AUTHORIZED USER',
                                style: text.titleMedium?.copyWith(
                                  color: Cyber.green,
                                  letterSpacing: 1.5,
                                  shadows: Cyber.glow(Cyber.green, blur: 16),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        TextFormField(
                          controller: _nameController,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Full name',
                            prefixIcon: Icon(Icons.person_outline_rounded),
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty)
                              ? 'Enter a name'
                              : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _pinController,
                          keyboardType: TextInputType.number,
                          maxLength: 4,
                          decoration: const InputDecoration(
                            labelText: '4-digit keypad PIN',
                            prefixIcon: Icon(Icons.dialpad_rounded),
                          ),
                          validator: (v) =>
                              (v == null || !RegExp(r'^\d{4}$').hasMatch(v))
                                  ? 'Enter a 4-digit PIN'
                                  : null,
                        ),
                        const SizedBox(height: 6),
                        TextFormField(
                          controller: _uidController,
                          decoration: const InputDecoration(
                            labelText: 'RFID card UID',
                            hintText: 'e.g. A1B2C3D4',
                            prefixIcon: Icon(Icons.credit_card_rounded),
                            helperText: 'Needed for "RFID only" and '
                                '"RFID + PIN" access methods.',
                            helperMaxLines: 2,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: NeonButton(
                            label: _waitingForTap
                                ? 'Waiting for card...'
                                : 'Scan card at door',
                            icon: Icons.nfc_rounded,
                            color: Cyber.cyan,
                            ghost: true,
                            compact: true,
                            onPressed: _waitingForTap ? null : _scanRfidCard,
                          ),
                        ),
                        if (_waitingForTap) ...[
                          const SizedBox(height: 12),
                          const HudNotice(
                            color: Cyber.cyan,
                            icon: Icons.contactless_outlined,
                            message: 'Tap the new card on the door reader '
                                'within 30 seconds.',
                          ),
                        ],
                        const SizedBox(height: 24),
                        NeonButton(
                          label: 'Save & sync to door',
                          icon: Icons.save_rounded,
                          expand: true,
                          loading: _saving,
                          onPressed: _submit,
                        ),
                      ],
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
