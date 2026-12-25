import 'ui_text.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import 'api.dart';
import 'catalog_controller.dart';
import 'design.dart';
import 'field_label.dart';

import 'package:dio/dio.dart';

import 'common_widgets.dart';
import 'features.dart';
import 'account_form.dart';
import 'appearance.dart';
import 'filters.dart';

import 'session.dart';

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});
  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  final search = TextEditingController();
  final scroll = ScrollController();
  late final CatalogController catalog;

  @override
  void initState() {
    super.initState();
    catalog = CatalogController(ref.read(sessionProvider).api);
    scroll.addListener(loadNearEnd);
    catalog.refresh();
  }

  @override
  void dispose() {
    catalog.dispose();
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  void loadNearEnd() {
    // At most one extra page on a forward scroll. Keep the explicit
    // load-more and retry buttons available to assistive technology.
    if (!scroll.hasClients ||
        !catalog.more ||
        catalog.busy ||
        catalog.error != null) {
      return;
    }
    if (scroll.offset > 0 &&
        scroll.position.extentAfter < 360 &&
        scroll.position.userScrollDirection == ScrollDirection.reverse) {
      catalog.next();
    }
  }

  Future<void> submit([Json? filters]) {
    if (scroll.hasClients) scroll.jumpTo(0);
    return catalog.search(search.text, filters ?? catalog.filters);
  }

  Future<void> refresh() {
    final session = ref.read(sessionProvider);
    if (session.id != null) ref.read(storeProvider).changes.add(session.owner);
    return catalog.refresh();
  }

  Future<void> filter() async {
    final result = await Navigator.of(context).push<Json>(
      MaterialPageRoute(builder: (_) => Filters(catalog.api, catalog.filters)),
    );
    if (mounted && result != null) await submit(result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final session = ref.watch(sessionProvider);
    return Scaffold(
      drawer: Drawer(
        child: SafeArea(
          child: ListView(
            children: [
              ListTile(title: const Wordmark()),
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
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: Text('تنظیمات'),
                onTap: () {
                  Navigator.pop(context);
                  pushScreen(context, const SettingsPage());
                },
              ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text('حساب کاربری'),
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
        title: const Wordmark(),
        actions: [
          IconButton(
            tooltip: 'تنظیمات',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => pushScreen(context, const SettingsPage()),
          ),
          IconButton(
            tooltip: 'حساب کاربری',
            onPressed: () => context.push('/account'),
            icon: session.name == null
                ? const Icon(Icons.account_circle_outlined)
                : CircleAvatar(
                    radius: 15,
                    backgroundColor: colors.primaryContainer,
                    child: Text(
                      session.name!.characters.first.toUpperCase(),
                      style: TextStyle(
                        color: colors.onPrimaryContainer,
                        fontSize: 15,
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: ListenableBuilder(
              listenable: catalog,
              builder: (context, _) {
                final featured = catalog.browsing && catalog.items.isNotEmpty;
                final start = featured ? 1 : 0;
                return RefreshIndicator(
                  onRefresh: refresh,
                  child: CustomScrollView(
                    controller: scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      if (session.expired)
                        SliverToBoxAdapter(
                          child: ListTile(
                            leading: const Icon(Icons.lock_clock_outlined),
                            title: const Text('نشست شما پایان یافته است.'),
                            trailing: TextButton(
                              onPressed: () => context.push('/account'),
                              child: const Text('ورود دوباره'),
                            ),
                          ),
                        ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: search,
                                  maxLength: 120,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) => submit(),
                                  decoration: InputDecoration(
                                    hintText: 'جست‌وجوی اثر یا نویسنده',
                                    counterText: '',
                                    prefixIcon: IconButton(
                                      tooltip: 'جست‌وجو',
                                      icon: const Icon(Icons.search_rounded),
                                      onPressed: () => submit(),
                                    ),
                                    suffixIcon: ValueListenableBuilder(
                                      valueListenable: search,
                                      builder: (context, value, _) =>
                                          value.text.isEmpty
                                          ? const SizedBox.shrink()
                                          : IconButton(
                                              tooltip: 'پاک کردن جست‌وجو',
                                              icon: const Icon(Icons.close),
                                              onPressed: () {
                                                search.clear();
                                                submit();
                                              },
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              IconButton.filled(
                                icon: Icon(
                                  catalog.filters.isEmpty
                                      ? Icons.tune_rounded
                                      : Icons.filter_alt,
                                ),
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(52, 52),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                tooltip: 'فیلتر و ترتیب',
                                onPressed: filter,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (catalog.filters.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  '${persianNumber(catalog.filters.length)} فیلتر فعال',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                                TextButton.icon(
                                  onPressed: () => submit(const {}),
                                  icon: const Icon(
                                    Icons.filter_alt_off_outlined,
                                  ),
                                  label: const Text('پاک کردن فیلترها'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (featured)
                        SliverToBoxAdapter(
                          child: _Spotlight(catalog.items.first),
                        ),
                      if (!catalog.browsing || catalog.items.length > start)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                            child: SectionTitle(
                              catalog.browsing
                                  ? 'تازه‌های کتابخانه'
                                  : 'نتایج جست‌وجو',
                            ),
                          ),
                        ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverList.builder(
                          itemCount: catalog.items.length - start,
                          itemBuilder: (context, i) {
                            final n = catalog.items[start + i];
                            return _CatalogBook(n, key: ValueKey(n.id));
                          },
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: catalog.busy
                                ? const CircularProgressIndicator()
                                : catalog.error != null
                                ? Notice(problem(catalog.error), catalog.retry)
                                : catalog.more
                                ? OutlinedButton(
                                    onPressed: catalog.next,
                                    child: const Text('آثار بیشتر'),
                                  )
                                : catalog.items.isEmpty
                                ? const Text('اثری پیدا نشد.')
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Spotlight extends StatelessWidget {
  const _Spotlight(this.novel);
  final Novel novel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(23),
        color: colors.surfaceContainer,
        child: Stack(
          children: [
            Positioned.fill(
              child: ExcludeSemantics(
                child: SvgPicture.asset(
                  'assets/nightfall.svg',
                  fit: BoxFit.cover,
                  alignment: const Alignment(-.7, 0),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      colors.surfaceContainer.withValues(alpha: .02),
                      colors.surfaceContainer.withValues(alpha: .93),
                      colors.surfaceContainer,
                    ],
                    stops: const [0.19, .56, 1],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: FractionallySizedBox(
                alignment: Alignment.centerRight,
                widthFactor: .61,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.comic ? 'کمیک تازه' : 'تازه‌ترین انتشار',
                      style: theme.textTheme.labelLarge!.copyWith(
                        color: colors.secondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      novel.title,
                      style: theme.textTheme.headlineSmall!.copyWith(
                        height: 1.45,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      novel.author,
                      style: TextStyle(color: colors.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_stories_outlined,
                          color: colors.primary,
                          size: 19,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'مشاهدهٔ اثر',
                            style: theme.textTheme.labelLarge!.copyWith(
                              color: colors.primary,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          color: colors.primary,
                          size: 18,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Positioned.fill(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: () =>
                      context.push('/novels/${novel.id}', extra: novel),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogBook extends StatelessWidget {
  const _CatalogBook(this.novel, {super.key});
  final Novel novel;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), c = t.colorScheme;
    return Card(
      child: InkWell(
        onTap: () => context.push('/novels/${novel.id}', extra: novel),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(width: 68, height: 96, child: Cover(novel.cover)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      style: t.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      novel.author,
                      style: t.textTheme.bodyMedium!.copyWith(
                        color: c.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${persianNumber(novel.chapters)} فصل',
                          style: t.textTheme.labelLarge!.copyWith(
                            color: c.primary,
                          ),
                        ),
                        if (novel.comic || novel.genres.isNotEmpty)
                          Text(
                            novel.comic ? 'کمیک' : novel.genres.first,
                            style: t.textTheme.labelMedium!.copyWith(
                              color: c.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, color: c.onSurfaceVariant, size: 20),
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
  bool visible = false;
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
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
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
      if (mounted) {
        setState(() {
          error =
              s.id == null && e is DioException && e.response?.statusCode == 401
              ? 'نام کاربری یا رمز عبور اشتباه است. دوباره تلاش کنید.'
              : problem(e);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget failure(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Semantics(
      liveRegion: true,
      child: Text(
        error!,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = ref.read(sessionProvider);
    return Scaffold(
      appBar: AppBar(title: Text('حساب کاربری')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (s.id == null) ...[
              const Center(child: Wordmark()),
              const SizedBox(height: 22),
              FieldLabel(
                'نام کاربری یا ایمیل',
                child: TextField(
                  controller: username,
                  textInputAction: TextInputAction.next,
                  textDirection: TextDirection.ltr,
                  autofillHints: const [AutofillHints.username],
                ),
              ),
              const SizedBox(height: 16),
              FieldLabel(
                'رمز عبور',
                child: TextField(
                  controller: password,
                  obscureText: !visible,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                  decoration: InputDecoration(
                    suffixIcon: PasswordVisibility(
                      visible: visible,
                      toggle: () => setState(() => visible = !visible),
                    ),
                  ),
                  textDirection: TextDirection.ltr,
                  autofillHints: const [AutofillHints.password],
                  onSubmitted: (_) {
                    if (!busy) submit();
                  },
                ),
              ),
              if (error != null) failure(context),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy ? null : submit,
                child: Text(busy ? 'لطفاً صبر کنید…' : 'ورود'),
              ),
            ] else ...[
              Text(s.name!, style: Theme.of(context).textTheme.headlineMedium),
              FutureBuilder(
                future: account,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return Notice(
                      problem(snap.error),
                      () => setState(() {
                        account = s.api.account();
                      }),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (snap.data?['email'] case final String address)
                          SelectableText(
                            address,
                            textDirection: TextDirection.ltr,
                          ),
                        Text(
                          snap.hasData
                              ? 'موجودی کیف پول · ${persianNumber(snap.requireData['balance'] as int)} سکه'
                              : 'دریافت موجودی…',
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            if (s.id != null) ...[
              ListTile(
                title: Text('کیف پول و تاریخچه'),
                onTap: () =>
                    pushScreen(context, const FeaturePage('کیف پول', 'wallet')),
              ),
            ],
            for (final option
                in s.id == null
                    ? [('ثبت نام', AccountAction.register)]
                    : [
                        ('تغییر نشانی ایمیل', AccountAction.email),
                        ('تغییر رمز عبور', AccountAction.password),
                        ('تغییر تلفن همراه', AccountAction.phone),
                        (signOutOthers, AccountAction.revokeOthers),
                      ])
              TextButton(
                onPressed: () async {
                  final ok = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => AccountForm(option.$2)),
                  );
                  if (ok != true || !context.mounted) return;
                  if (option.$2 == AccountAction.email && s.id != null) {
                    setState(() => account = s.api.account());
                  }
                  message(context, switch (option.$2) {
                    AccountAction.register => 'حساب ساخته شد. وارد حساب شوید.',
                    AccountAction.email => 'نشانی جدید برای ورود فعال شد.',
                    AccountAction.revokeOthers =>
                      'از حساب در دستگاه‌های دیگر خارج شدید.',
                    _ => 'تغییر ذخیره شد.',
                  });
                },
                child: Text(option.$1),
              ),
            if (s.id != null) ...[
              if (error != null) failure(context),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: busy ? null : submit,
                child: Text('خروج از حساب'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
