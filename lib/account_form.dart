import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'field_label.dart';

import 'package:dio/dio.dart';

import 'api.dart';

const usernameHelp = '۳ تا ۳۰ نویسه از حروف و ارقام انگلیسی یا زیرخط (_)';
const newPasswordHelp =
    '۱۰ تا ۱۲۸ نویسهٔ انگلیسی، دست‌کم یک حرف بزرگ، یک حرف کوچک، یک رقم و یک نماد مانند @ یا #، بدون فاصله';

bool validUsername(String text) =>
    RegExp(r'^[a-zA-Z0-9_]{3,30}$').hasMatch(text);

bool validNewPassword(String text) =>
    RegExp(r'^[!-~]{10,128}$').hasMatch(text) &&
    RegExp('[A-Z]').hasMatch(text) &&
    RegExp('[a-z]').hasMatch(text) &&
    RegExp('[0-9]').hasMatch(text) &&
    RegExp('[^A-Za-z0-9]').hasMatch(text);

const signOutOthers = 'خروج از دستگاه‌های دیگر';

class PasswordVisibility extends StatelessWidget {
  const PasswordVisibility({
    required this.visible,
    required this.toggle,
    super.key,
  });
  final bool visible;
  final VoidCallback toggle;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: visible ? 'پنهان کردن رمز عبور' : 'نمایش رمز عبور',
    onPressed: toggle,
    icon: Icon(
      visible ? Icons.visibility_off_outlined : Icons.visibility_outlined,
    ),
  );
}

enum AccountAction { register, phone, password, email, revokeOthers }

class AccountForm extends ConsumerStatefulWidget {
  const AccountForm(this.action, {super.key});
  final AccountAction action;
  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
  final visible = <String>{};
  final values = <String, String>{};
  final form = GlobalKey<FormState>();
  bool busy = false;
  String? error;
  Future<void> submit() async {
    if (!form.currentState!.validate() || busy) return;
    final session = ref.read(sessionProvider);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      switch (widget.action) {
        case AccountAction.register:
          await session.api.client.post<void>('register', data: values);
        case AccountAction.revokeOthers:
          await session.api.client.put<void>(
            'account',
            data: {...values, 'action': 'revoke_others'},
          );
        case AccountAction.phone:
          await session.api.client.put<void>(
            'account',
            data: {...values, 'action': 'phone', 'phone': values['phone']},
          );
        case AccountAction.email:
          await session.api.client.put<void>(
            'account',
            data: {...values, 'action': 'email'},
          );
        case AccountAction.password:
          await session.api.client.put<void>(
            'account',
            data: {...values, 'action': 'password'},
          );
          await session.logout();
      }
      if (mounted) {
        TextInput.finishAutofillContext();
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = e is DioException && e.response?.statusCode == 403
              ? 'رمز عبور فعلی اشتباه است.'
              : problem(e);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = switch (widget.action) {
      AccountAction.register => [
        'username',
        'email',
        'password',
        'password_confirmation',
      ],
      AccountAction.revokeOthers => ['current_password'],
      AccountAction.phone => ['phone', 'current_password'],
      AccountAction.email => ['email', 'current_password'],
      AccountAction.password => [
        'current_password',
        'password',
        'password_confirmation',
      ],
    };
    final labels = {
      'username': 'نام کاربری',
      'email': widget.action == AccountAction.email ? 'ایمیل جدید' : 'ایمیل',
      'password': 'رمز عبور جدید',
      'password_confirmation': 'تکرار رمز عبور',
      'phone': 'تلفن همراه (+98)',
      'current_password': 'رمز عبور فعلی',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (widget.action) {
          AccountAction.revokeOthers => signOutOthers,
          AccountAction.register => 'ثبت نام',
          AccountAction.password => 'تغییر رمز عبور',
          AccountAction.phone => 'تغییر تلفن همراه',
          AccountAction.email => 'تغییر نشانی ایمیل',
        }),
      ),
      body: SafeArea(
        child: Form(
          key: form,
          child: AutofillGroup(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (widget.action == AccountAction.revokeOthers)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 20),
                    child: Text(
                      'با وارد کردن رمز فعلی، از حساب خود در سایر مرورگرها و دستگاه‌ها خارج می‌شوید. این دستگاه وارد حساب می‌ماند.',
                    ),
                  ),
                for (final f in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FieldLabel(
                      labels[f]!,
                      child: TextFormField(
                        enabled: !busy,
                        decoration: InputDecoration(
                          suffixIcon: f.contains('password')
                              ? PasswordVisibility(
                                  visible: visible.contains(f),
                                  toggle: () => setState(() {
                                    if (!visible.remove(f)) visible.add(f);
                                  }),
                                )
                              : null,
                          helperText: switch (f) {
                            'username' => usernameHelp,
                            'password' => newPasswordHelp,
                            _ => null,
                          },
                          helperMaxLines: 6,
                          errorMaxLines: 6,
                        ),
                        enableSuggestions: false,
                        obscureText:
                            f.contains('password') && !visible.contains(f),
                        autocorrect: false,
                        textDirection: TextDirection.ltr,
                        autofillHints: [
                          switch (f) {
                            'username' => AutofillHints.newUsername,
                            'email' => AutofillHints.email,
                            'phone' => AutofillHints.telephoneNumber,
                            'current_password' => AutofillHints.password,
                            _ => AutofillHints.newPassword,
                          },
                        ],
                        keyboardType: f == 'email'
                            ? TextInputType.emailAddress
                            : f == 'phone'
                            ? TextInputType.phone
                            : TextInputType.text,
                        onChanged: (v) => values[f] = v,
                        validator: (v) {
                          if (f != 'phone' && (v == null || v.isEmpty)) {
                            return 'این فیلد الزامی است.';
                          }
                          if (f == 'username' && !validUsername(v!)) {
                            return usernameHelp;
                          }
                          if (f == 'password' && !validNewPassword(v!)) {
                            return newPasswordHelp;
                          }
                          if (f == 'password_confirmation' &&
                              v != values['password']) {
                            return 'رمزهای عبور یکسان نیستند.';
                          }
                          return null;
                        },
                      ),
                    ),
                  ),
                if (error != null) Text(error!),
                FilledButton(
                  onPressed: busy ? null : submit,
                  child: Text(
                    busy
                        ? 'لطفاً صبر کنید…'
                        : widget.action == AccountAction.revokeOthers
                        ? signOutOthers
                        : 'ثبت',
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
