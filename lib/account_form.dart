import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'api.dart';

enum AccountAction { register, recovery, phone, password }

class AccountForm extends ConsumerStatefulWidget {
  const AccountForm(this.action, {super.key});
  final AccountAction action;
  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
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
        case AccountAction.recovery:
          await session.api.client.post<void>('recovery', data: values);
        case AccountAction.phone:
          await session.api.client.put<void>(
            'account',
            data: {...values, 'action': 'phone', 'phone': values['phone']},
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
      if (mounted) setState(() => error = problem(e));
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
      AccountAction.recovery => ['email'],
      AccountAction.phone => ['phone', 'current_password'],
      AccountAction.password => [
        'current_password',
        'password',
        'password_confirmation',
      ],
    };
    const labels = {
      'username': 'نام کاربری',
      'email': 'ایمیل',
      'password': 'رمز عبور جدید',
      'password_confirmation': 'تکرار رمز عبور',
      'phone': 'تلفن همراه (+98)',
      'current_password': 'رمز عبور فعلی',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(switch (widget.action) {
          AccountAction.register => 'ثبت نام',
          AccountAction.recovery => 'بازیابی رمز',
          AccountAction.password => 'تغییر رمز عبور',
          AccountAction.phone => 'تغییر تلفن همراه',
        }),
      ),
      body: SafeArea(
        child: Form(
          key: form,
          child: AutofillGroup(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                for (final f in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextFormField(
                      enabled: !busy,
                      obscureText: f.contains('password'),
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
                      decoration: InputDecoration(labelText: labels[f]),
                      onChanged: (v) => values[f] = v,
                      validator: (v) {
                        if (f != 'phone' && (v == null || v.isEmpty)) {
                          return 'این فیلد الزامی است.';
                        }
                        if (f == 'password' && (v?.length ?? 0) < 10) {
                          return 'حداقل ۱۰ نویسه وارد کنید.';
                        }
                        if (f == 'password_confirmation' &&
                            v != values['password']) {
                          return 'رمزهای عبور یکسان نیستند.';
                        }
                        return null;
                      },
                    ),
                  ),
                if (error != null) Text(error!),
                FilledButton(
                  onPressed: busy ? null : submit,
                  child: Text(busy ? 'لطفاً صبر کنید…' : 'ثبت'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
