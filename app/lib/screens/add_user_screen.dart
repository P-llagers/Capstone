import 'dart:async';
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/access_user.dart';
import '../services/mqtt_service.dart';
import '../services/supabase_service.dart';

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
    return Scaffold(
      appBar: AppBar(title: const Text('Add Authorized User')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: ListView(
            children: [
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Full Name',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _pinController,
                keyboardType: TextInputType.number,
                maxLength: 4,
                decoration: const InputDecoration(
                  labelText: '4-Digit Keypad PIN',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || !RegExp(r'^\d{4}$').hasMatch(v))
                    ? 'Enter a 4-digit PIN'
                    : null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _uidController,
                      decoration: const InputDecoration(
                        labelText: 'RFID Card UID (e.g. A1B2C3D4)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _waitingForTap ? null : _scanRfidCard,
                    icon: const Icon(Icons.nfc),
                    label: Text(_waitingForTap ? 'Tap Card...' : 'Scan Card'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _saving ? null : _submit,
                child: Text(_saving ? 'Saving...' : 'Save & Sync to Door Lock'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
