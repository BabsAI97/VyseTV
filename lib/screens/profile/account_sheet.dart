import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/account/account.dart';
import '../../widgets/common.dart';

/// Sign in or create an account: a dialog on wide screens, a full-height sheet on phones.
Future<void> showAccountSheet(BuildContext context, {bool register = false, bool changePassword = false}) {
  final body = _AccountForm(register: register, changePassword: changePassword);
  if (Layout.isPhone(context)) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: VyseColors.bg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(child: body),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .65),
    builder: (context) => Dialog(
      backgroundColor: VyseColors.bg,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: VyseColors.stroke),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(child: body),
      ),
    ),
  );
}

class _AccountForm extends StatefulWidget {
  const _AccountForm({required this.register, required this.changePassword});
  final bool register;
  final bool changePassword;

  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  late bool _register = widget.register;
  final _identity = TextEditingController(); // sign in: email or username
  final _email = TextEditingController();
  final _username = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _current = TextEditingController(); // change password: the current one
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  // forgot password: 0 = off, 1 = ask for the email, 2 = enter the code and a new password
  int _reset = 0;
  final _code = TextEditingController();
  Timer? _resendTimer;
  int _resendIn = 0;
  bool _resent = false;

  /// Signed in and changing the password (not in the forgot-password steps).
  bool get _change => widget.changePassword && _reset == 0;

  // live username check
  Timer? _check;
  String? _usernameNote; // null = nothing to say yet
  bool _usernameOk = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _username.addListener(_onUsername);
    for (final c in [_identity, _email, _name, _password, _code, _current]) {
      c.addListener(() {
        if (_error != null) setState(() => _error = null);
      });
    }
  }

  @override
  void dispose() {
    _check?.cancel();
    _resendTimer?.cancel();
    for (final c in [_identity, _email, _username, _name, _password, _code, _current]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onUsername() {
    final v = _username.text.trim().toLowerCase();
    _check?.cancel();
    if (v.isEmpty) {
      setState(() {
        _usernameNote = null;
        _usernameOk = false;
        _checking = false;
      });
      return;
    }
    if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(v)) {
      setState(() {
        _usernameNote = v.length < 3 ? 'At least 3 characters' : 'Letters, numbers, _ and . only (max 20)';
        _usernameOk = false;
        _checking = false;
      });
      return;
    }
    setState(() => _checking = true);
    _check = Timer(const Duration(milliseconds: 400), () async {
      final problem = await Account.usernameProblem(v);
      if (!mounted || _username.text.trim().toLowerCase() != v) return;
      setState(() {
        _checking = false;
        _usernameOk = problem == null || problem == 'unknown';
        _usernameNote = switch (problem) {
          null => '@$v is yours to take',
          'unknown' => "Couldn't check @$v right now",
          'reserved' => "That one isn't available",
          _ => '@$v is taken',
        };
      });
    });
  }

  bool get _canSubmit {
    if (_busy) return false;
    if (_reset == 1) return _identity.text.trim().isNotEmpty;
    if (_reset == 2) return _code.text.length == 6 && _password.text.length >= 8;
    if (_change) return _current.text.isNotEmpty && _password.text.length >= 8;
    if (_register) {
      return _email.text.contains('@') && _usernameOk && _password.text.length >= 8;
    }
    return _identity.text.trim().isNotEmpty && _password.text.isNotEmpty;
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    if (_reset > 0) return _submitReset();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_change) {
        await Account.changePassword(_current.text, _password.text);
      } else if (_register) {
        await Account.register(email: _email.text, username: _username.text, name: _name.text, password: _password.text);
      } else {
        await Account.signIn(_identity.text, _password.text);
      }
      if (!mounted) return;
      final u = Account.user.value;
      Navigator.of(context).pop();
      if (u != null) {
        showToast(
          context,
          Text(
            _change ? 'Password changed' : (_register ? 'Welcome to Rabbit Ears, @${u.username}' : 'Signed in as @${u.username}'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          icon: Icons.check_circle_rounded,
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = Account.describe(e, signingIn: !_register && !_change));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _switch(bool register) => setState(() {
    _register = register;
    _reset = 0;
    _error = null;
  });

  void _startReset() => setState(() {
    if (widget.changePassword) _identity.text = Account.user.value?.email ?? '';
    _reset = 1;
    _register = false;
    _error = null;
  });

  void _cooldown() {
    _resendTimer?.cancel();
    setState(() => _resendIn = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn--);
      if (_resendIn <= 0) t.cancel();
    });
  }

  Future<void> _submitReset() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_reset == 1) {
        await Account.requestPasswordReset(_identity.text);
        if (!mounted) return;
        _code.clear();
        _password.clear();
        setState(() {
          _reset = 2;
          _resent = false;
        });
        _cooldown();
      } else {
        await Account.resetPassword(_identity.text, _code.text, _password.text);
        if (!mounted) return;
        final u = Account.user.value;
        Navigator.of(context).pop();
        showToast(
          context,
          Text(
            u == null ? 'Password changed' : 'Password changed · signed in as @${u.username}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          icon: Icons.check_circle_rounded,
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = Account.describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    if (_resendIn > 0 || _busy) return;
    _cooldown();
    try {
      await Account.requestPasswordReset(_identity.text);
      if (mounted) setState(() => _resent = true);
    } catch (e) {
      if (mounted) setState(() => _error = Account.describe(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(phone ? 20 : 30, phone ? 14 : 26, phone ? 20 : 30, phone ? 22 : 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (phone)
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 18),
                decoration: BoxDecoration(color: VyseColors.ink.withValues(alpha: .2), borderRadius: BorderRadius.circular(2)),
              ),
            ),
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  gradient: LinearGradient(colors: [VyseColors.accent, VyseColors.accent.withValues(alpha: .55)]),
                  boxShadow: [BoxShadow(color: VyseColors.accent.withValues(alpha: .35), blurRadius: 16)],
                ),
                child: const Icon(Icons.person_rounded, color: Colors.black),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Text(
                        _reset > 0 ? 'Reset your password' : (_change ? 'Change password' : (_register ? 'Create your account' : 'Welcome back')),
                        key: ValueKey('$_register$_reset'),
                        style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -.4),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(switch (_reset) {
                      1 => "We'll email you a 6-digit code.",
                      2 => 'If that account exists, a code is on its way to its email.',
                      _ when _change => 'Your other devices will be signed out.',
                      _ => _register ? 'Your list, history and profile on every device.' : 'Sign in to pick up where you left off.',
                    }, style: TextStyle(fontSize: 12.5, color: VyseColors.textDim)),
                  ],
                ),
              ),
              if (!phone)
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: VyseColors.textDim),
                ),
            ],
          ),
          const SizedBox(height: 20),
          if (_reset == 0 && !widget.changePassword) ...[_ModeSwitch(register: _register, onChanged: _switch), const SizedBox(height: 18)],
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_reset == 2) ...[
                  _Field(
                    controller: _code,
                    label: 'Code',
                    hint: '6 digits from the email',
                    icon: Icons.pin_outlined,
                    keyboard: TextInputType.number,
                    autofocus: true,
                    formatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                    onSubmit: _submit,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _resendIn > 0 ? null : _resend,
                      child: Text(
                        _resendIn > 0 ? (_resent ? 'New code sent · resend in ${_resendIn}s' : 'Resend code in ${_resendIn}s') : 'Resend code',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _resendIn > 0 ? VyseColors.textFaint : VyseColors.accent),
                      ),
                    ),
                  ),
                ] else if (_change)
                  _Field(
                    controller: _current,
                    label: 'Current password',
                    hint: 'Your password now',
                    icon: Icons.lock_outline_rounded,
                    obscure: !_showPassword,
                    autofocus: true,
                    onSubmit: _submit,
                  )
                else if (_register) ...[
                  _Field(controller: _name, label: 'Display name', hint: 'What friends see', icon: Icons.badge_outlined, onSubmit: _submit),
                  const SizedBox(height: 12),
                  _Field(
                    controller: _username,
                    label: 'Username',
                    hint: 'Pick something unique',
                    icon: Icons.alternate_email_rounded,
                    onSubmit: _submit,
                    lowercase: true,
                    trailing: _checking
                        ? SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: VyseColors.textDim))
                        : (_usernameNote == null
                              ? null
                              : Icon(
                                  _usernameOk ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                                  size: 19,
                                  color: _usernameOk ? const Color(0xFF3DDC97) : const Color(0xFFFF8A8C),
                                )),
                  ),
                  if (_usernameNote != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                      child: Text(_usernameNote!, style: TextStyle(fontSize: 12, color: _usernameOk ? const Color(0xFF3DDC97) : const Color(0xFFFF8A8C))),
                    ),
                  const SizedBox(height: 12),
                  _Field(
                    controller: _email,
                    label: 'Email',
                    hint: 'you@example.com',
                    icon: Icons.mail_outline_rounded,
                    keyboard: TextInputType.emailAddress,
                    onSubmit: _submit,
                  ),
                ] else
                  _Field(
                    controller: _identity,
                    label: 'Email or username',
                    hint: 'Your email or username',
                    icon: Icons.person_outline_rounded,
                    keyboard: TextInputType.emailAddress,
                    autofocus: !phone || _reset == 1,
                    onSubmit: _submit,
                  ),
                if (_reset != 1) ...[
                  if (_reset == 0) const SizedBox(height: 12),
                  _Field(
                    controller: _password,
                    label: _reset == 2 || _change ? 'New password' : 'Password',
                    hint: _register || _reset == 2 || _change ? 'At least 8 characters' : 'Your password',
                    icon: Icons.lock_outline_rounded,
                    obscure: !_showPassword,
                    onSubmit: _submit,
                    trailing: IconButton(
                      tooltip: _showPassword ? 'Hide password' : 'Show password',
                      onPressed: () => setState(() => _showPassword = !_showPassword),
                      icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 19, color: VyseColors.textDim),
                    ),
                  ),
                  if ((_register || _reset == 2 || _change) && _password.text.isNotEmpty && _password.text.length < 8)
                    Padding(
                      padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
                      child: Text('At least 8 characters', style: TextStyle(fontSize: 12, color: VyseColors.textDim)),
                    ),
                  if (!_register && _reset == 0)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _startReset,
                        child: Text(
                          _change ? 'Forgot your current password?' : 'Forgot password?',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: _error == null
                ? const SizedBox(width: double.infinity)
                : Container(
                    margin: const EdgeInsets.only(top: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: const Color(0xFFFF4D4F).withValues(alpha: .12),
                      border: Border.all(color: const Color(0xFFFF4D4F).withValues(alpha: .3)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 18, color: Color(0xFFFF8A8C)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(fontSize: 13, color: Color(0xFFFFB3B4), fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 20),
          ListenableBuilder(
            listenable: Listenable.merge([_identity, _email, _password, _code, _current]),
            builder: (context, _) => _Submit(
              label: switch (_reset) {
                1 => 'Send code',
                2 => 'Set new password',
                _ when _change => 'Change password',
                _ => _register ? 'Create account' : 'Sign in',
              },
              busy: _busy,
              enabled: _canSubmit,
              onTap: _submit,
            ),
          ),
          if (!_change) ...[
            const SizedBox(height: 14),
            Center(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _reset > 0 ? 'Remembered it?' : (_register ? 'Already have an account?' : 'New to Rabbit Ears?'),
                    style: TextStyle(fontSize: 13, color: VyseColors.textDim),
                  ),
                  TextButton(
                    onPressed: () => _switch(_reset > 0 ? false : !_register),
                    child: Text(
                      _reset > 0 ? (widget.changePassword ? 'Back' : 'Back to sign in') : (_register ? 'Sign in' : 'Create one'),
                      style: TextStyle(fontWeight: FontWeight.w800, color: VyseColors.accent),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({required this.register, required this.onChanged});
  final bool register;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 44,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: VyseColors.ink.withValues(alpha: .05), borderRadius: BorderRadius.circular(14)),
    child: LayoutBuilder(
      builder: (context, c) => Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: register ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: c.maxWidth / 2,
              decoration: BoxDecoration(color: VyseColors.ink.withValues(alpha: .14), borderRadius: BorderRadius.circular(10)),
            ),
          ),
          Row(
            children: [
              for (final (v, label) in const [(false, 'Sign in'), (true, 'Create account')])
                Expanded(
                  child: Pressable(
                    onTap: () => onChanged(v),
                    builder: (context, hovered, _) => Center(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: register == v ? Colors.white : (hovered ? VyseColors.text : VyseColors.textDim),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    required this.hint,
    required this.icon,
    required this.onSubmit,
    this.obscure = false,
    this.keyboard,
    this.trailing,
    this.autofocus = false,
    this.lowercase = false,
    this.formatters,
  });
  final TextEditingController controller;
  final String label;
  final String hint;
  final IconData icon;
  final VoidCallback onSubmit;
  final bool obscure;
  final TextInputType? keyboard;
  final Widget? trailing;
  final bool autofocus;
  final bool lowercase;
  final List<TextInputFormatter>? formatters;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VyseColors.textDim),
        ),
      ),
      TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboard,
        autofocus: autofocus,
        autocorrect: false,
        inputFormatters: formatters,
        enableSuggestions: !obscure && !lowercase,
        textInputAction: TextInputAction.next,
        onSubmitted: (_) => onSubmit(),
        onChanged: lowercase
            ? (v) {
                final low = v.toLowerCase();
                if (low != v) {
                  controller.value = controller.value.copyWith(
                    text: low,
                    selection: TextSelection.collapsed(offset: low.length),
                  );
                }
              }
            : null,
        style: const TextStyle(fontSize: 14.5),
        cursorColor: VyseColors.accent,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: VyseColors.textFaint, fontSize: 14),
          prefixIcon: Icon(icon, size: 19, color: VyseColors.textFaint),
          suffixIcon: trailing == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Center(widthFactor: 1, child: trailing),
                ),
          filled: true,
          fillColor: VyseColors.ink.withValues(alpha: .05),
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: VyseColors.ink.withValues(alpha: .06)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: VyseColors.accent.withValues(alpha: .7), width: 1.5),
          ),
        ),
      ),
    ],
  );
}

class _Submit extends StatelessWidget {
  const _Submit({required this.label, required this.busy, required this.enabled, required this.onTap});
  final String label;
  final bool busy;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: enabled ? onTap : null,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed && enabled ? .98 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: enabled || busy ? (hovered ? Colors.white : VyseColors.ink.withValues(alpha: .93)) : VyseColors.ink.withValues(alpha: .1),
          boxShadow: [if (enabled && hovered) BoxShadow(color: VyseColors.ink.withValues(alpha: .2), blurRadius: 18)],
        ),
        child: busy
            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.black))
            : Text(
                label,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: enabled ? Colors.black : VyseColors.textFaint),
              ),
      ),
    ),
  );
}
