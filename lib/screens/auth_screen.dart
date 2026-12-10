import 'package:flutter/material.dart';

import '../data/auth_view_model.dart';
import '../widgets/report_ui.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.viewModel});
  final AuthViewModel viewModel;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _registering = false;
  bool _hidePassword = true;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final success = _registering
        ? await widget.viewModel.register(name: _name.text, email: _email.text, password: _password.text)
        : await widget.viewModel.login(email: _email.text, password: _password.text);
    if (!mounted || success) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(widget.viewModel.error ?? 'Please try again.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
              children: [
                Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: const Color(0xFFDDF3E8), borderRadius: BorderRadius.circular(20)),
                  child: const Icon(Icons.eco_rounded, size: 38, color: ecoGreen),
                ),
                const SizedBox(height: 24),
                Text(
                  _registering ? 'Create your EcoFix account' : 'Make Sibu cleaner, together.',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(color: ecoDark, fontWeight: FontWeight.w800, height: 1.12),
                ),
                const SizedBox(height: 8),
                Text(
                  _registering ? 'Join your community and track local environmental issues.' : 'Sign in to report issues and follow their progress.',
                  style: const TextStyle(color: Color(0xFF68756D), height: 1.4),
                ),
                const SizedBox(height: 26),
                Form(
                  key: _formKey,
                  child: Column(children: [
                    if (_registering) ...[
                      TextFormField(
                        controller: _name,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(labelText: 'Full name', prefixIcon: Icon(Icons.person_outline)),
                        validator: (value) {
  final name = value?.trim() ?? '';

  if (name.isEmpty) {
    return 'Enter your name';
  }

  if (name.length < 2 || name.length > 80) {
    return 'Name must contain 2 to 80 characters';
  }

  return null;
},
                      ),
                      const SizedBox(height: 13),
                    ],
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(labelText: 'Email address', prefixIcon: Icon(Icons.email_outlined)),
                      validator: (value) => value == null || !value.contains('@') ? 'Enter a valid email address' : null,
                    ),
                    const SizedBox(height: 13),
                    TextFormField(
                      controller: _password,
                      obscureText: _hidePassword,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => _hidePassword = !_hidePassword),
                          icon: Icon(_hidePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        ),
                      ),
                      validator: (value) => value == null || value.length < 6 ? 'Password must be at least 6 characters' : null,
                    ),
                  ]),
                ),
                const SizedBox(height: 20),
                AnimatedBuilder(
                  animation: widget.viewModel,
                  builder: (context, _) => FilledButton(
                    onPressed: widget.viewModel.loading ? null : _submit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                    child: widget.viewModel.loading
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(_registering ? 'Create account' : 'Log in'),
                  ),
                ),
                TextButton(
                  onPressed: widget.viewModel.loading
    ? null
    : () => setState(() => _registering = !_registering),
                  child: Text(_registering ? 'Already have an account? Log in' : 'New to EcoFix? Create an account'),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(color: const Color(0xFFEAF2EC), borderRadius: BorderRadius.circular(13)),
                  child: const Text(
                    'Sign in securely with your registered EcoFix account. An internet connection is required.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: ecoDark),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
