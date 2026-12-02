import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'media.dart';
import 'features.dart';
import 'account_form.dart';
import 'appearance.dart';
import 'filters.dart';

import 'dart:typed_data';

import 'session.dart';

String fa(int number) => number
    .toString()
    .split('')
    .map((c) => c == '-' ? '−' : '۰۱۲۳۴۵۶۷۸۹'[int.parse(c)])
    .join();

class Notice extends StatelessWidget {
  const Notice(this.message, this.retry, {super.key});
  final String message;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: retry,
          icon: const Icon(Icons.refresh),
          label: const Text('تلاش دوباره'),
        ),
      ],
    ),
  );
}

class Cover extends ConsumerStatefulWidget {
  const Cover(this.number, {super.key});
  final int number;
  @override
  ConsumerState<Cover> createState() => _CoverState();
}

class _CoverState extends ConsumerState<Cover> {
  late Future<Uint8List> bytes = load();
  Future<Uint8List> load() =>
      CoverCache.read(ref.read(sessionProvider).origin, widget.number);
  @override
  void didUpdateWidget(Cover old) {
    super.didUpdateWidget(old);
    if (old.number != widget.number) bytes = load();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: FutureBuilder(
        future: bytes,
        builder: (context, snap) => snap.hasData
            ? SvgPicture.memory(
                snap.requireData,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
              )
            : const Center(child: Icon(Icons.menu_book)),
      ),
    ),
  );
}

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});
  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  final search = TextEditingController();
  final novels = <Novel>[];
  int generation = 0, page = 0;
  bool busy = true, more = false;
  String query = '';
  Json filters = {};
  Object? error;
  @override
  void initState() {
    super.initState();
    load(reset: true);
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load({bool reset = false}) async {
    if (!reset && busy) return;
    final session = ref.read(sessionProvider);
    if (reset && session.id != null) {
      ref.read(storeProvider).changes.add(session.owner);
    }
    final request = ++generation;
    if (reset) {
      page = 0;
      novels.clear();
      query = search.text.trim();
      more = false;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = ref.read(sessionProvider).api;
      final data = filters.isEmpty
          ? await api.novels(query, page + 1)
          : BookPage(
              await api.get(
                'novels',
                query: {...filters, 'q': query, 'page': page + 1},
              ),
              Novel.from,
            );
      if (!mounted || request != generation) return;
      setState(() {
        novels.addAll(data.items);
        page++;
        more = data.more;
        busy = false;
      });
    } catch (e) {
      if (mounted && request == generation) {
        setState(() {
          error = e;
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      drawer: Drawer(
        child: SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text('نویمَن', style: theme.textTheme.headlineSmall),
              ),
              for (final entry in [
                ('انتشارهای تازه', 'releases', Icons.new_releases_outlined),
                ('رتبه‌بندی', 'rankings', Icons.leaderboard_outlined),
                ('گروه‌های ترجمه', 'groups', Icons.groups_outlined),
                if (ref.read(sessionProvider).id != null) ...[
                  ('نشان‌ها', 'library', Icons.bookmarks_outlined),
                  ('صندوق پیام', 'inbox', Icons.notifications_outlined),
                  ('کیف پول', 'wallet', Icons.account_balance_wallet_outlined),
                  ('پشتیبانی', 'tickets', Icons.support_agent),
                ],
              ])
                ListTile(
                  leading: Icon(entry.$3),
                  title: Text(entry.$1),
                  onTap: () {
                    Navigator.pop(context);
                    pushScreen(context, FeaturePage(entry.$1, entry.$2));
                  },
                ),
              const AppearanceTile(),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('حساب کاربری'),
                onTap: () {
                  Navigator.pop(context);
                  context.push('/account');
                },
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        title: const Text('نویمَن'),
        actions: [
          IconButton(
            tooltip: 'فیلتر و ترتیب',
            icon: Icon(filters.isEmpty ? Icons.tune : Icons.filter_alt),
            onPressed: () async {
              final result = await Navigator.of(context).push<Json>(
                MaterialPageRoute(
                  builder: (_) =>
                      Filters(ref.read(sessionProvider).api, filters),
                ),
              );
              if (mounted && result != null) {
                filters = result;
                load(reset: true);
              }
            },
          ),
          IconButton(
            tooltip: 'حساب کاربری',
            onPressed: () => context.push('/account'),
            icon: const Icon(Icons.account_circle_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => load(reset: true),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                sliver: SliverToBoxAdapter(
                  child: TextField(
                    controller: search,
                    maxLength: 120,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => load(reset: true),
                    decoration: InputDecoration(
                      hintText: 'جست‌وجوی رمان یا نویسنده',
                      counterText: '',
                      prefixIcon: IconButton(
                        tooltip: 'جست‌وجو',
                        icon: const Icon(Icons.search),
                        onPressed: () => load(reset: true),
                      ),
                      suffixIcon: IconButton(
                        tooltip: 'پاک کردن جست‌وجو',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          search.clear();
                          load(reset: true);
                        },
                      ),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    query.isEmpty ? 'تازه‌های رمان' : 'نتایج جست‌وجو',
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: novels.length,
                itemBuilder: (context, i) {
                  final n = novels[i];
                  return Card(
                    margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => context.push('/novels/${n.id}', extra: n),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 66,
                              height: 94,
                              child: Cover(n.cover),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    n.title,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  Text(n.author),
                                  const SizedBox(height: 8),
                                  Text(
                                    '${fa(n.chapters)} فصل',
                                    style: theme.textTheme.labelMedium,
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_left),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              SliverToBoxAdapter(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: busy
                        ? const CircularProgressIndicator()
                        : error != null
                        ? Notice(problem(error), load)
                        : more
                        ? OutlinedButton(
                            onPressed: load,
                            child: const Text('رمان‌های بیشتر'),
                          )
                        : novels.isEmpty
                        ? const Text('رمانی پیدا نشد.')
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});
  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  final username = TextEditingController(), password = TextEditingController();
  bool busy = false;
  String? error;
  Future<Json>? account;
  @override
  void initState() {
    super.initState();
    final s = ref.read(sessionProvider);
    if (s.id != null) account = s.api.account();
  }

  @override
  void dispose() {
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final s = ref.read(sessionProvider);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (s.id != null) {
        await s.logout();
      } else {
        await s.login(username.text, password.text);
      }
    } catch (e) {
      if (mounted) setState(() => error = problem(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.read(sessionProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('حساب کاربری')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const AppearanceTile(),
            const SizedBox(height: 16),
            if (s.id == null) ...[
              TextField(
                controller: username,
                textDirection: TextDirection.ltr,
                autofillHints: const [AutofillHints.username],
                decoration: const InputDecoration(
                  labelText: 'نام کاربری یا ایمیل',
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: password,
                obscureText: true,
                textDirection: TextDirection.ltr,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) {
                  if (!busy) submit();
                },
                decoration: const InputDecoration(labelText: 'رمز عبور'),
              ),
            ] else ...[
              Text(s.name!, style: Theme.of(context).textTheme.headlineMedium),
              FutureBuilder(
                future: account,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return Notice(
                      problem(snap.error),
                      () => setState(() => account = s.api.account()),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      snap.hasData
                          ? 'موجودی کیف پول · ${fa(snap.requireData['balance'] as int)} سکه'
                          : 'دریافت موجودی…',
                    ),
                  );
                },
              ),
            ],
            if (s.id != null) ...[
              ListTile(
                title: const Text('کیف پول و تاریخچه'),
                onTap: () =>
                    pushScreen(context, const FeaturePage('کیف پول', 'wallet')),
              ),
              FutureBuilder(
                future: ref.read(storeProvider).enabled(s.owner),
                builder: (context, snap) => SwitchListTile(
                  title: const Text('همگام‌سازی موقعیت خواندن'),
                  subtitle: const Text(
                    'فصل خوانده‌شده و جای متن را در حساب شما ذخیره می‌کند تا روی دستگاه دیگری ادامه دهید. با خاموش کردن، پیشرفت جدید فقط روی همین دستگاه ذخیره می‌شود.',
                  ),
                  value: snap.data ?? false,
                  onChanged: !snap.hasData
                      ? null
                      : (v) async {
                          await ref.read(storeProvider).enable(s.owner, v);
                          if (mounted) setState(() {});
                        },
                ),
              ),
            ],
            for (final option
                in s.id == null
                    ? [
                        ('ثبت نام', AccountAction.register),
                        ('بازیابی رمز', AccountAction.recovery),
                      ]
                    : [
                        ('تغییر رمز عبور', AccountAction.password),
                        ('تغییر تلفن همراه', AccountAction.phone),
                      ])
              TextButton(
                onPressed: () async {
                  final ok = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => AccountForm(option.$2)),
                  );
                  if (ok == true && context.mounted) {
                    message(context, switch (option.$2) {
                      AccountAction.register =>
                        'حساب ساخته شد. ایمیل تأیید را بررسی و وارد حساب شوید.',
                      AccountAction.recovery => 'اگر حسابی وجود داشته باشد، پیوند بازیابی ارسال می‌شود.',
                      _ => 'تغییر ذخیره شد.',
                    });
                  }
                },
                child: Text(option.$1),
              ),
            if (s.id != null) ...[
              TextButton(
                onPressed: () async {
                  try {
                    await firstParty(s.origin, '/account');
                  } catch (e) {
                    if (context.mounted) message(context, problem(e));
                  }
                },
                child: const Text('تغییر و تأیید نشانی ایمیل'),
              ),
              FutureBuilder(
                future: account,
                builder: (context, snap) {
                  if (snap.data?['verified'] != false) {
                    return const SizedBox.shrink();
                  }
                  return ListTile(
                    leading: const Icon(Icons.mark_email_unread_outlined),
                    title: const Text('درخواست پیوند تأیید ایمیل'),
                    subtitle: Text(
                      'برای تأیید مالکیت نشانی ${snap.requireData['email']} استفاده می‌شود.',
                    ),
                    onTap: () async {
                      try {
                        await s.api.client.post<void>('account/verification');
                        if (context.mounted) {
                          message(context, 'درخواست پیوند تأیید ثبت شد.');
                        }
                      } catch (e) {
                        if (context.mounted) message(context, problem(e));
                      }
                    },
                  );
                },
              ),
            ],
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('پاک کردن تصاویر موقت جلدها'),
              subtitle: const Text(
                'فقط جلدهای ذخیره‌شده روی این دستگاه پاک می‌شوند. هنگام مرور دوباره دریافت می‌شوند.',
              ),
              onTap: () async {
                try {
                  await CoverCache.clear();
                  if (context.mounted) message(context, 'تصاویر جلد پاک شدند.');
                } catch (e) {
                  if (context.mounted) message(context, problem(e));
                }
              },
            ),
            if (error != null) Text(error!),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: busy ? null : submit,
              child: Text(
                busy
                    ? 'لطفاً صبر کنید…'
                    : s.id == null
                    ? 'ورود'
                    : 'خروج از حساب',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
