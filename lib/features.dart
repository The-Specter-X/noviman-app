import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'field_label.dart';
import 'catalog.dart' show Cover, Notice;
import 'session.dart';
import 'reactions.dart';
import 'ui_text.dart';

Future<void> pushScreen(BuildContext context, Widget screen) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
void message(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
String stateLabel(Object? s) =>
    const {
      'completed': 'انجام شد',
      'failed': 'پرداخت ناموفق',
      'created': 'منتظر تأیید',
      'pending': 'در انتظار پرداخت',
      'cancelled': 'لغو شد',
      'insufficient': 'موجودی ناکافی',
      'price_changed': 'قیمت تغییر کرد',
      'owned': 'خریداری شده',
      'unknown': 'در انتظار بررسی',
      'requesting': 'در حال اتصال',
    }[s] ??
    'در انتظار بررسی';
Future<void> firstParty(Uri origin, String path) async {
  final dest = origin.resolve(path);
  if (dest.origin != origin.origin ||
      dest.userInfo.isNotEmpty ||
      !path.startsWith('/') ||
      path.startsWith('//')) {
    throw const ApiProblem('نشانی معتبر نیست.');
  }
  if (!await launchUrl(dest, mode: LaunchMode.externalApplication)) {
    throw const ApiProblem('مرورگر در دسترس نیست.');
  }
}

String operationId() {
  final rng = Random.secure(),
      bytes = List.generate(16, (_) => rng.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final s = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

Future<void> startCheckout(
  BuildContext context,
  Session session,
  String kind,
  int item,
  String label,
) async {
  if (session.id == null) {
    message(context, 'برای خرید وارد حساب شوید و سپس دوباره انتخاب کنید.');
    return;
  }
  final api = session.api, id = operationId();
  try {
    final wallet = await api.get('wallet');
    if (!context.mounted) return;
    if (wallet['mode'] == 'disabled') {
      message(context, 'افزایش موجودی در این سرور فعال نیست.');
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('ادامه در مرورگر'),
        content: Text(
          '$label\nموجودی شما · ${persianNumber(wallet['balance'])} سکه\nپرداخت نهایی است.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('بازگشت'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('باز کردن مرورگر'),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted || session.api != api) return;
    final order = (await api.client.post<Json>(
      'orders',
      data: {'kind': kind, 'item': item, 'operation': id},
    )).data!;
    if (!context.mounted || session.api != api) return;
    final path = order['path'] as String;
    if (order['id'] != id || Uri.parse(path).path != '/mobile/checkout/$id') {
      throw const ApiProblem('پیوند خرید معتبر نیست.');
    }
    session.lastOrder = id;
    await firstParty(session.origin, path);
  } catch (e) {
    if (!context.mounted) return;
    try {
      final order = await api.get('orders/$id');
      if (context.mounted) {
        message(context, 'وضعیت سفارش · ${stateLabel(order['state'])}');
      }
    } catch (_) {
      if (context.mounted) message(context, problem(e));
    }
  }
}

class FeaturePage extends ConsumerStatefulWidget {
  const FeaturePage(
    this.title,
    this.path, {
    super.key,
    this.query = const {},
    this.novel,
    this.translation,
    this.parent,
    this.group,
    this.ticket,
    this.ticketInfo,
  });
  final String title, path;
  final Map<String, dynamic> query;
  final int? novel, translation, parent, group, ticket;
  final Json? ticketInfo;
  @override
  ConsumerState<FeaturePage> createState() => _FeaturePageState();
}

class _FeaturePageState extends ConsumerState<FeaturePage>
    with WidgetsBindingObserver {
  final rows = <Json>[];
  final confirmedTickets = <int, Json>{};
  final scroll = ScrollController();
  int page = 0, generation = 0;
  late Map<String, dynamic> query = Map.of(widget.query);
  bool busy = false, more = false, mutating = false;
  Object? error;
  bool retryReset = true;
  Json meta = {};
  final revealed = <int>{};
  Session get session => ref.read(sessionProvider);
  bool get thread =>
      widget.path.endsWith('/discussion') || widget.path.endsWith('/replies');
  bool get wallet => widget.path == 'wallet';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load(reset: true);
  }

  @override
  void dispose() {
    scroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && wallet) load(reset: true);
  }

  Future<void> load({bool reset = false}) async {
    if (busy && !reset) return;
    final n = ++generation, requested = reset ? 1 : page + 1;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await session.api.get(
        widget.path,
        query: {
          ...query,
          if (widget.ticket != null) 'order': 'newest',
          'page': requested,
        },
      );
      if (!mounted || n != generation) return;
      setState(() {
        if (reset) {
          rows.clear();
          meta = data;
        }
        final incoming = (data['data'] as List).cast<Json>();
        if (widget.path == 'tickets') {
          final ids = incoming.map((r) => r['id']).toSet();
          confirmedTickets.removeWhere((id, _) => ids.contains(id));
          rows.removeWhere((r) => ids.contains(r['id']));
          if (reset) rows.addAll(confirmedTickets.values.toList().reversed);
        }
        rows.addAll(incoming);
        page = requested;
        more = data['more'] == true;
      });
    } catch (e) {
      if (mounted && n == generation) {
        setState(() {
          error = e;
          retryReset = reset;
          if (thread &&
              e is DioException &&
              [401, 403, 404].contains(e.response?.statusCode)) {
            rows.clear();
            meta = {};
            more = false;
          }
        });
      }
    } finally {
      if (mounted && n == generation) setState(() => busy = false);
    }
  }

  Future<void> act(Future<void> Function() action) async {
    if (mutating) return;
    if (session.id == null) {
      message(context, 'برای ادامه وارد حساب شوید.');
      return;
    }
    setState(() => mutating = true);
    try {
      await action();
      if (mounted) await load(reset: true);
    } catch (e) {
      if (mounted) message(context, problem(e));
    } finally {
      if (mounted) setState(() => mutating = false);
    }
  }

  Future<void> post(String path, Object body) => act(() async {
    await session.api.client.post<void>(path, data: body);
  });
  Future<void> openTicket(Json ticket) async {
    await pushScreen(
      context,
      FeaturePage(
        ticket['subject'],
        'tickets/${ticket['id']}',
        ticket: ticket['id'],
        ticketInfo: ticket,
      ),
    );
    if (mounted) await load(reset: true);
  }

  Future<void> writeTicket() async {
    if (session.id == null || mutating) return;
    final api = session.api, previous = rows.map((r) => r['id'] as int).toSet();
    var operation = operationId();
    (String, String)? sentDraft;
    var acceptedWithoutReceipt = false;
    Json? receipt;
    setState(() => mutating = true);
    try {
      final sent = await showDialog<ComposeResult>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ComposeDialog(
          subject: widget.ticket == null,
          attachment: false,
          title: 'پیام پشتیبانی',
          send: (draft) async {
            if (widget.ticket != null) {
              await api.client.post<void>(
                widget.path,
                data: {'body': draft.body},
              );
              return;
            }
            final nextDraft = (draft.subject, draft.body);
            if (sentDraft != nextDraft && sentDraft != null) {
              if (acceptedWithoutReceipt) {
                throw const ApiProblem(
                  'درخواست قبلی پذیرفته شده است. برای پیگیری، موضوع و متن اولیه را برگردانید.',
                );
              }
              operation = operationId();
            }
            sentDraft = nextDraft;
            if (!acceptedWithoutReceipt) {
              receipt = await api.createTicket(
                draft.subject,
                draft.body,
                operation,
              );
              acceptedWithoutReceipt = receipt == null;
            }
            receipt ??= await api.findSubmittedTicket(
              draft.subject,
              draft.body,
              previous,
            );
          },
        ),
      );
      if (!mounted || sent == null || session.api != api) return;
      if (receipt case final Json row) {
        setState(() {
          confirmedTickets[row['id'] as int] = row;
          rows.removeWhere((r) => r['id'] == row['id']);
          rows.insert(0, row);
        });
        if (scroll.hasClients) scroll.jumpTo(0);
        await openTicket(row);
      } else {
        await load(reset: true);
      }
    } finally {
      if (mounted) setState(() => mutating = false);
    }
  }

  Future<void> compose({int? reply, bool review = false}) async {
    if (session.id == null) {
      message(context, 'برای ارسال وارد حساب شوید.');
      return;
    }
    final draft = await showDialog<ComposeResult>(
      context: context,
      builder: (_) => ComposeDialog(
        subject: false,
        attachment: thread,
        title: review ? 'نوشتن نقد' : 'نوشتن دیدگاه',
      ),
    );
    if (draft == null || !mounted) return;
    await act(() async {
      final data = <String, dynamic>{
        'body': draft.body,
        'kind': review ? 'review' : 'comment',
        'spoiler': draft.spoiler ? 1 : 0,
        'parent_id': ?reply,
        'translation_id': ?widget.translation,
      };
      if (draft.file != null) {
        final f = draft.file!;
        if (await f.length() > 3 * 1024 * 1024) {
          throw const ApiProblem('حداکثر حجم تصویر ۳ مگابایت است.');
        }
        data['image'] = MultipartFile.fromBytes(
          await f.readAsBytes(),
          filename: f.name,
        );
      }
      await session.api.client.post<void>(
        'novels/${widget.novel}/discussion',
        data: draft.file == null ? data : FormData.fromMap(data),
      );
    });
  }

  bool get groupPosts => widget.path.endsWith('/posts');

  ReactionBar reactionBar(Json item, Map emoji, String type, int target) =>
      ReactionBar(
        key: ValueKey((session.owner, type, target)),
        emoji: emoji,
        summary: item,
        onChange: (key) async {
          if (session.id == null) {
            message(context, 'برای ادامه وارد حساب شوید.');
            return null;
          }
          return (await session.api.client.put<Json>(
            'reactions',
            data: {
              'type': type,
              'target': target,
              'emoji': key,
              'translation_id': ?widget.translation,
            },
          )).data!;
        },
      );

  Future<void> writeGroupPost() async {
    final api = session.api;
    var operation = operationId();
    (String, String)? previous;
    final sent = await showDialog<ComposeResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ComposeDialog(
        subject: true,
        attachment: false,
        title: 'انتشار اطلاعیهٔ گروه',
        send: (draft) async {
          final content = (draft.subject, draft.body);
          if (previous != null && previous != content) {
            operation = operationId();
          }
          previous = content;
          await api.client.post<Json>(
            widget.path,
            data: {
              'title': draft.subject,
              'body': draft.body,
              'operation': operation,
            },
          );
        },
      ),
    );
    if (sent != null && mounted && session.api == api) await load(reset: true);
  }

  void openNotice(Json notice) {
    if (notice['group_id'] case final int id) {
      pushScreen(
        context,
        FeaturePage(
          'اطلاعیه‌های گروه',
          'groups/$id/posts',
          query: {if (notice['post_id'] != null) 'post': notice['post_id']},
        ),
      );
    } else if (notice['novel_id'] case final int id) {
      context.push('/novels/$id');
    }
  }

  Widget row(Json r) {
    if (groupPosts) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                meta['group']['name'],
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Text(r['title'], style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              SelectableText(r['body']),
              const SizedBox(height: 8),
              Text(
                r['created_at'],
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: 12),
              reactionBar(r, meta['emoji'] as Map, 'post', r['id'] as int),
            ],
          ),
        ),
      );
    }
    if (r['novel'] case final Json book) {
      final n = Novel.from(book);
      return ListTile(
        leading: SizedBox(width: 40, height: 56, child: Cover(n.cover)),
        title: Text(n.title),
        subtitle: Text('فصل ${persianNumber(r['number'])} · ${r['group']}'),
        trailing: Text(
          widget.path == 'owned'
              ? 'خریداری‌شده'
              : r['price'] == 0
              ? 'رایگان'
              : '${persianNumber(r['price'])} سکه',
        ),
        onTap: () => context.push('/novels/${n.id}', extra: n),
      );
    }
    if (r.containsKey('genres')) {
      final n = Novel.from(r);
      return ListTile(
        leading: SizedBox(width: 40, height: 56, child: Cover(n.cover)),
        title: Text(n.title),
        subtitle: Text(n.author),
        onTap: () => context.push('/novels/${n.id}', extra: n),
      );
    }
    if (widget.path == 'groups') {
      final name = r['name'] as String;
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          leading: GroupAvatar(name),
          title: Text(name),
          subtitle: Text(
            r['bio'],
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => pushScreen(
            context,
            FeaturePage(name, 'groups/${r['id']}', group: r['id']),
          ),
        ),
      );
    }
    if (wallet) {
      return ListTile(
        leading: Icon(
          r['coins'] < 0
              ? Icons.remove_circle_outline
              : Icons.add_circle_outline,
        ),
        title: Text('${persianNumber(r['coins'])} سکه'),
        subtitle: Text(r['description']),
      );
    }
    if (widget.path == 'inbox') {
      return ListTile(
        title: Text(r['title']),
        onTap: r['group_id'] != null || r['novel_id'] != null
            ? () => openNotice(r)
            : null,
        trailing: IconButton(
          tooltip: 'خواندم',
          icon: const Icon(Icons.done),
          onPressed: () => post('inbox/${r['id']}', {}),
        ),
      );
    }
    if (widget.path == 'tickets') {
      return ListTile(
        title: Text(r['subject']),
        subtitle: Text("${r['reference']} · ${r['status']}"),
        onTap: () => openTicket(r),
      );
    }
    if (!thread) {
      return ListTile(title: Text(r['author']), subtitle: Text(r['body']));
    }
    final id = r['id'] as int,
        hidden = r['spoiler'] == true && !revealed.contains(id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(r['author'], style: Theme.of(context).textTheme.titleMedium),
            if (hidden)
              TextButton(
                onPressed: () => setState(() => revealed.add(id)),
                child: Text('نمایش اسپویلر'),
              )
            else ...[
              Text(r['body']),
              if (r['image'] case final String path)
                CommentImage(
                  key: ValueKey((session.owner, path)),
                  api: session.api,
                  path: path,
                ),
            ],
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: () => post('comments/$id/vote', {'value': 1}),
                  icon: const Icon(Icons.thumb_up_outlined),
                  label: Text(persianNumber(r['likes'])),
                ),
                TextButton.icon(
                  onPressed: () => post('comments/$id/vote', {'value': -1}),
                  icon: const Icon(Icons.thumb_down_outlined),
                  label: Text(persianNumber(r['dislikes'])),
                ),
                if (widget.parent == null)
                  TextButton(
                    onPressed: () => pushScreen(
                      context,
                      FeaturePage(
                        'پاسخ‌ها',
                        'comments/$id/replies',
                        novel: widget.novel,
                        translation: widget.translation,
                        parent: id,
                      ),
                    ),
                    child: Text('پاسخ‌ها · ${persianNumber(r['replies'])}'),
                  ),
                IconButton(
                  tooltip: 'گزارش',
                  onPressed: () =>
                      reportContent(context, session, id, series: false),
                  icon: const Icon(Icons.flag_outlined),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> header() {
    if (wallet && meta.isNotEmpty) {
      return [
        Text(
          'موجودی · ${persianNumber(meta['balance'])} سکه',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        ListTile(
          leading: const Icon(Icons.collections_bookmark_outlined),
          title: Text('ترجمه‌های خریداری‌شده'),
          onTap: () => pushScreen(
            context,
            const FeaturePage('ترجمه‌های خریداری‌شده', 'owned'),
          ),
        ),
        if (meta['mode'] == 'disabled')
          Text('افزایش موجودی در این سرور فعال نیست.'),
        for (final p in meta['packages'])
          ListTile(
            title: Text(p['name']),
            subtitle: Text('${persianNumber(p['coins'])} سکه'),
            trailing: p['rials'] > 0
                ? Text('${persianNumber(p['rials'])} ریال')
                : null,
            onTap: meta['mode'] == 'disabled' || p['rials'] == 0
                ? null
                : () => act(
                    () => startCheckout(
                      context,
                      session,
                      'topup',
                      p['id'],
                      '${p['name']} · ${persianNumber(p['rials'])} ریال',
                    ),
                  ),
          ),
        if ((meta['orders'] as List).isNotEmpty) const Divider(),
        for (final o in meta['orders'])
          ListTile(
            title: Text(o['kind'] == 'topup' ? 'افزایش موجودی' : 'خرید ترجمه'),
            subtitle: Text(stateLabel(o['state'])),
            trailing: Text('${persianNumber(o['coins'])} سکه'),
          ),
        const Divider(),
        Text('گردش حساب'),
      ];
    }
    if (groupPosts) {
      return [
        if (meta['can_publish'] == true && !query.containsKey('post'))
          OutlinedButton.icon(
            onPressed: writeGroupPost,
            icon: const Icon(Icons.edit_outlined),
            label: Text('انتشار اطلاعیهٔ گروه'),
          ),
      ];
    }
    if (widget.group != null && meta.isNotEmpty) {
      return [
        Card(
          margin: const EdgeInsets.only(bottom: 16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    GroupAvatar(widget.title),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(meta['bio']),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton(
                    onPressed: () => act(() async {
                      await session.api.client.put<void>(
                        'groups/${widget.group}/follow',
                        data: {'active': meta['following'] != true},
                      );
                    }),
                    child: Text(
                      meta['following'] == true
                          ? 'لغو دنبال‌کردن'
                          : 'دنبال کردن',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => pushScreen(
            context,
            FeaturePage('اطلاعیه‌های گروه', 'groups/${widget.group}/posts'),
          ),
          icon: const Icon(Icons.campaign_outlined),
          label: Text('اطلاعیه‌های گروه'),
        ),
        const SizedBox(height: 12),
        Text('آثار گروه', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
      ];
    }
    if (widget.path == 'rankings') {
      return [
        DropdownButton<String>(
          value: query['sort'] ?? 'bookmarks',
          items:
              const {
                    'bookmarks': 'بیشترین نشان',
                    'readers': 'بیشترین خواننده',
                    'buyers': 'بیشترین خریدار',
                    'newest': 'تازه‌ترین',
                    'oldest': 'قدیمی‌ترین',
                    'alphabet': 'الفبا',
                  }.entries
                  .map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  )
                  .toList(),
          onChanged: (v) {
            query['sort'] = v;
            load(reset: true);
          },
        ),
      ];
    }
    if (thread) {
      if (meta.isEmpty) return [];
      return [
        if (widget.parent == null && widget.translation == null)
          Wrap(
            spacing: 8,
            children: [
              for (final t in ['comments', 'reviews'])
                ChoiceChip(
                  label: Text(t == 'reviews' ? 'نقدها' : 'دیدگاه‌ها'),
                  selected: (query['tab'] ?? 'comments') == t,
                  onSelected: (_) {
                    query['tab'] = t;
                    load(reset: true);
                  },
                ),
            ],
          ),
        if (meta['emoji'] case final Map emoji)
          reactionBar(
            meta,
            emoji,
            meta['type'] as String,
            meta['target'] as int,
          ),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: () => compose(
                reply: widget.parent,
                review: query['tab'] == 'reviews',
              ),
              icon: const Icon(Icons.edit_outlined),
              label: Text(
                widget.parent != null
                    ? 'نوشتن پاسخ'
                    : query['tab'] == 'reviews'
                    ? 'نوشتن نقد'
                    : 'نوشتن دیدگاه',
              ),
            ),
            if (widget.parent == null && widget.translation == null)
              PopupMenuButton<int>(
                tooltip: 'ثبت امتیاز',
                onSelected: (v) =>
                    post('novels/${widget.novel}/rating', {'score': v}),
                itemBuilder: (_) => List.generate(
                  10,
                  (i) => PopupMenuItem(
                    value: i + 1,
                    child: Text(persianNumber(i + 1)),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('ثبت امتیاز'),
                ),
              ),
          ],
        ),
      ];
    }
    if (widget.path.startsWith('tickets')) {
      final ticket = meta['ticket'] as Json? ?? widget.ticketInfo;
      return [
        if (ticket != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SelectableText(
              "${ticket['reference']} · ${ticket['status']}",
            ),
          ),
        OutlinedButton.icon(
          onPressed: mutating || busy ? null : writeTicket,
          icon: const Icon(Icons.edit),
          label: Text(widget.ticket == null ? 'درخواست جدید' : 'پاسخ'),
        ),
      ];
    }
    if (widget.path == 'inbox' && rows.isNotEmpty) {
      return [
        TextButton(
          onPressed: () => post('inbox/all', {}),
          child: Text('همه را خواندم'),
        ),
      ];
    }
    return [];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        IconButton(
          tooltip: 'به‌روزرسانی',
          onPressed: () => load(reset: true),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: () => load(reset: true),
        child: ListView.builder(
          controller: scroll,
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: rows.length + 2,
          itemBuilder: (ctx, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: header(),
              );
            }
            if (i <= rows.length) return row(rows[i - 1]);
            if (error != null) {
              return Notice(problem(error), () => load(reset: retryReset));
            }
            if (busy || mutating && !widget.path.startsWith('tickets')) {
              return const Center(child: CircularProgressIndicator());
            }
            if (more) {
              return TextButton(onPressed: load, child: Text('بیشتر'));
            }
            return rows.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'هنوز موردی ثبت نشده است.',
                      textAlign: TextAlign.center,
                    ),
                  )
                : const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
}

class GroupAvatar extends StatelessWidget {
  const GroupAvatar(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: CircleAvatar(
        backgroundColor: colors.secondaryContainer,
        foregroundColor: colors.onSecondaryContainer,
        child: Text(name.trim().characters.firstOrNull ?? '–'),
      ),
    );
  }
}

class CommentImage extends StatefulWidget {
  const CommentImage({super.key, required this.api, required this.path});
  final Api api;
  final String path;
  @override
  State<CommentImage> createState() => _CommentImageState();
}

class _CommentImageState extends State<CommentImage> {
  late final Future<Uint8List> bytes = load();

  Future<Uint8List> load() async {
    final path = widget.path;
    if (!RegExp(
      r'^/(storage|api/v1/media)/comments/[a-zA-Z0-9_-]+\.(webp|png|jpe?g)$',
    ).hasMatch(path)) {
      throw const ApiProblem('نشانی تصویر معتبر نیست.');
    }
    final response = await widget.api.client.get<List<int>>(
      widget.api.origin.resolve(path).toString(),
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data!);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: bytes,
    builder: (context, snap) {
      if (snap.hasData) {
        return Image.memory(
          snap.requireData,
          height: 144,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
        );
      }
      if (snap.hasError) return const Icon(Icons.broken_image_outlined);
      return const SizedBox(
        height: 144,
        child: Center(child: CircularProgressIndicator()),
      );
    },
  );
}

Future<void> reportContent(
  BuildContext context,
  Session session,
  int id, {
  required bool series,
}) async {
  if (session.id == null) {
    message(context, 'برای ثبت گزارش وارد حساب شوید.');
    return;
  }
  final api = session.api;
  final target = series ? 'novels' : 'comments';
  final result = await showDialog<ComposeResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ComposeDialog(
      title: series ? 'گزارش اثر' : 'گزارش دیدگاه',
      attachment: false,
      subject: false,
      report: true,
      send: (draft) async {
        if (api != session.api || !context.mounted) {
          throw const ApiProblem('حساب تغییر کرد. دوباره وارد شوید.');
        }
        await api.client.post<void>(
          '$target/$id/report',
          data: {'reason': draft.body},
        );
      },
    ),
  );
  if (result != null && context.mounted && session.api == api) {
    message(context, 'گزارش برای بررسی ثبت شد.');
  }
}

class ComposeResult {
  ComposeResult(this.body, this.subject, this.spoiler, this.file);
  final String body, subject;
  final bool spoiler;
  final XFile? file;
}

class ComposeDialog extends StatefulWidget {
  const ComposeDialog({
    super.key,
    required this.title,
    required this.subject,
    required this.attachment,
    this.report = false,
    this.send,
  });
  final String title;
  final bool subject, attachment, report;
  final Future<void> Function(ComposeResult)? send;
  @override
  State<ComposeDialog> createState() => _ComposeDialogState();
}

class _ComposeDialogState extends State<ComposeDialog> {
  final body = TextEditingController(), subject = TextEditingController();
  XFile? file;
  bool spoiler = false, sending = false;
  String? error;
  Future<void> submit() async {
    if (sending) return;
    final draft = ComposeResult(
      body.text.trim(),
      subject.text.trim(),
      spoiler,
      file,
    );
    if ((draft.body.isEmpty && file == null) ||
        (widget.subject && draft.subject.isEmpty)) {
      setState(
        () => error = widget.subject
            ? 'موضوع و متن درخواست را وارد کنید.'
            : 'متن پیام را وارد کنید.',
      );
      return;
    }
    setState(() {
      sending = true;
      error = null;
    });
    try {
      await widget.send?.call(draft);
      if (mounted) Navigator.pop(context, draft);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = problem(e);
          sending = false;
        });
      }
    }
  }

  @override
  void dispose() {
    body.dispose();
    subject.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !sending,
    child: AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.subject)
              FieldLabel(
                'موضوع',
                child: TextField(
                  enabled: !sending,
                  controller: subject,
                  maxLength: 150,
                ),
              ),
            FieldLabel(
              widget.report ? 'دلیل گزارش' : 'متن',
              child: TextField(
                enabled: !sending,
                controller: body,
                maxLength: widget.report ? 500 : null,
                minLines: 2,
                maxLines: 5,
              ),
            ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (widget.attachment) ...[
              CheckboxListTile(
                value: spoiler,
                onChanged: (v) => setState(() => spoiler = v ?? false),
                title: Text('حاوی اسپویلر'),
              ),
              TextButton.icon(
                onPressed: () async {
                  final picked = await openFile(
                    acceptedTypeGroups: [
                      XTypeGroup(
                        label: 'تصویر',
                        mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
                      ),
                    ],
                  );
                  if (mounted && picked != null) setState(() => file = picked);
                },
                icon: const Icon(Icons.attachment),
                label: Text(file?.name ?? 'انتخاب تصویر'),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: sending ? null : () => Navigator.pop(context),
          child: Text('بازگشت'),
        ),
        FilledButton(
          onPressed: sending ? null : submit,
          child: Text(sending ? 'در حال ارسال…' : 'ارسال'),
        ),
      ],
    ),
  );
}
