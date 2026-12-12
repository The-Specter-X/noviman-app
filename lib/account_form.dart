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

enum AccountAction { register, recovery, phone, password, email }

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
      AccountAction.recovery => ['email'],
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
          AccountAction.register => 'ثبت نام',
          AccountAction.recovery => 'بازیابی رمز',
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
                for (final f in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FieldLabel(
                      labels[f]!,
                      child: TextFormField(
                        enabled: !busy,
                        decoration: InputDecoration(
                          helperText: switch (f) {
                            'username' => usernameHelp,
                            'password' => newPasswordHelp,
                            _ => null,
                          },
                          helperMaxLines: 6,
                          errorMaxLines: 6,
                        ),
                        enableSuggestions: false,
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

class EmailSettings extends ConsumerStatefulWidget {
  const EmailSettings({super.key});
  @override
  ConsumerState<EmailSettings> createState() => _EmailSettingsState();
}

class _EmailSettingsState extends ConsumerState<EmailSettings>
    with WidgetsBindingObserver {
  late Future<Json> account = ref.read(sessionProvider).api.account();
  bool sending = false;
  String? notice;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  void refresh() {
    final next = ref.read(sessionProvider).api.account();
    setState(() {
      account = next;
    });
  }

  Future<void> verify() async {
    if (sending) return;
    setState(() {
      sending = true;
      notice = null;
    });
    try {
      await ref
          .read(sessionProvider)
          .api
          .client
          .post<void>('account/verification');
      if (mounted) setState(() => notice = 'درخواست پیوند تأیید ثبت شد.');
    } catch (e) {
      if (mounted) setState(() => notice = problem(e));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('تغییر و تأیید نشانی ایمیل'),
      actions: [
        IconButton(
          tooltip: 'به‌روزرسانی',
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<Json>(
        future: account,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: refresh,
                child: Text('${problem(snap.error)} · تلاش دوباره'),
              ),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final info = snap.requireData;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('نشانی فعلی', style: Theme.of(context).textTheme.labelLarge),
              SelectableText(
                info['email'] as String,
                textDirection: TextDirection.ltr,
              ),
              Text(info['verified'] == true ? 'تأیید شده' : 'تأیید نشده'),
              if (info['verified'] == false)
                OutlinedButton(
                  onPressed: sending ? null : verify,
                  child: Text('درخواست پیوند تأیید ایمیل'),
                ),
              if (info['pending_email'] case final String email) ...[
                const SizedBox(height: 16),
                Text('در انتظار تأیید نشانی جدید'),
                SelectableText(email, textDirection: TextDirection.ltr),
              ],
              const SizedBox(height: 20),
              Text(
                'تا زمان تأیید ایمیل جدید، نشانی فعلی برای ورود فعال می‌ماند.',
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () async {
                  final changed = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => const AccountForm(AccountAction.email),
                    ),
                  );
                  if (mounted && changed == true) {
                    notice = 'درخواست تغییر ثبت شد. پیوند تأیید را در ایمیل جدید باز کنید.';
                    refresh();
                  }
                },
                child: Text('تغییر نشانی ایمیل'),
              ),
              if (notice != null)
                Semantics(liveRegion: true, child: Text(notice!)),
            ],
          );
        },
      ),
    ),
  );
}
