import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'ui_text.dart';

class TranslationGroup {
  const TranslationGroup(this.id, this.name, this.followers);
  TranslationGroup.fromJson(Json row)
    : this(
        row['id'] as int,
        row['name'] as String,
        row['follows_count'] as int? ?? 0,
      );
  final int id, followers;
  final String name;
}

Future<TranslationGroup?> pickGroup(
  BuildContext context,
  Api api, {
  int? series,
  int? selected,
  Set<int> alreadyRanked = const {},
}) => showModalBottomSheet<TranslationGroup>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (sheet) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
    child: FractionallySizedBox(
      heightFactor: .82,
      child: GroupDirectory(
        api: api,
        series: series,
        selected: selected,
        alreadyRanked: alreadyRanked,
      ),
    ),
  ),
);

class GroupDirectory extends StatefulWidget {
  const GroupDirectory({
    super.key,
    required this.api,
    this.series,
    this.selected,
    this.alreadyRanked = const {},
  });
  final Api api;
  final int? series, selected;
  final Set<int> alreadyRanked;
  @override
  State<GroupDirectory> createState() => _GroupDirectoryState();
}

class _GroupDirectoryState extends State<GroupDirectory> {
  final groups = <TranslationGroup>[];
  final scroll = ScrollController();
  Timer? debounce;
  int page = 0, request = 0;
  String query = '';
  bool busy = false, more = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load(reset: true);
  }

  @override
  void dispose() {
    debounce?.cancel();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load({bool reset = false}) async {
    final version = ++request, next = reset ? 1 : page + 1;
    setState(() {
      busy = true;
      error = null;
      if (reset) {
        groups.clear();
        page = 0;
        more = false;
      }
    });
    try {
      final path = widget.series == null
          ? 'groups'
          : 'novels/${widget.series}/groups';
      final data = await widget.api.get(
        path,
        query: {'page': next, if (query.isNotEmpty) 'q': query},
      );
      if (!mounted || version != request) return;
      final rows = (data['data'] as List).cast<Json>().map(
        TranslationGroup.fromJson,
      );
      setState(() {
        groups.addAll(rows);
        page = next;
        more = data['more'] == true;
      });
    } catch (e) {
      if (mounted && version == request) setState(() => error = problem(e));
    } finally {
      if (mounted && version == request) setState(() => busy = false);
    }
  }

  void search(String value) {
    ++request;
    debounce?.cancel();
    setState(() {
      query = value.trim();
      groups.clear();
      page = 0;
      more = false;
      busy = true;
      error = null;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    debounce = Timer(
      const Duration(milliseconds: 220),
      () => load(reset: true),
    );
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            onChanged: search,
            decoration: const InputDecoration(
              hintText: 'جست‌وجوی نام گروه',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        if (widget.series != null && query.isEmpty)
          ListTile(
            title: const Text('ترتیب پیشنهادی'),
            selected: widget.selected == null,
            onTap: () =>
                Navigator.pop(context, const TranslationGroup(0, '', 0)),
          ),
        Expanded(
          child: ListView(
            controller: scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              for (final group in groups)
                ListTile(
                  key: ValueKey(group.id),
                  title: Text(group.name),
                  subtitle: Text(
                    '${persianNumber(group.followers)} دنبال‌کننده',
                  ),
                  selected: group.id == widget.selected,
                  trailing:
                      widget.alreadyRanked.contains(group.id) ||
                          group.id == widget.selected
                      ? const Icon(Icons.check)
                      : null,
                  enabled: !widget.alreadyRanked.contains(group.id),
                  onTap: () => Navigator.pop(context, group),
                ),
              if (busy)
                const Center(child: CircularProgressIndicator())
              else if (error != null)
                ListTile(
                  title: Text(error!),
                  trailing: TextButton(
                    onPressed: () => load(reset: page == 0),
                    child: const Text('تلاش دوباره'),
                  ),
                )
              else if (more)
                TextButton(onPressed: load, child: const Text('گروه‌های بیشتر'))
              else if (groups.isEmpty)
                const ListTile(title: Text('گروهی پیدا نشد.')),
            ],
          ),
        ),
      ],
    ),
  );
}

class RankedGroupsScreen extends StatefulWidget {
  const RankedGroupsScreen({super.key, required this.api});
  final Api api;
  @override
  State<RankedGroupsScreen> createState() => _RankedGroupsScreenState();
}

class _RankedGroupsScreenState extends State<RankedGroupsScreen> {
  final groups = <TranslationGroup>[];
  List<int> previous = [];
  bool busy = true, loaded = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await widget.api.get('account/group-preferences');
      if (!mounted) return;
      final rows = (data['data'] as List).cast<Json>().map(
        TranslationGroup.fromJson,
      );
      setState(() {
        groups
          ..clear()
          ..addAll(rows);
        previous = groups.map((g) => g.id).toList();
        loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => error = problem(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> add() async {
    final choice = await pickGroup(
      context,
      widget.api,
      alreadyRanked: groups.map((g) => g.id).toSet(),
    );
    if (choice != null && mounted) setState(() => groups.add(choice));
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.client.put<Json>(
        'account/group-preferences',
        data: {'ids': groups.map((g) => g.id).toList(), 'previous': previous},
      );
      if (mounted) Navigator.pop(context, true);
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.response?.statusCode == 409) {
        await load();
        if (mounted && error == null) {
          setState(
            () => error = 'فهرست در دستگاه دیگری تغییر کرده است. ترتیب تازه را بررسی کنید.',
          );
        }
      } else {
        setState(() => error = problem(e));
      }
    } catch (e) {
      if (mounted) setState(() => error = problem(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void move(int from, int to) {
    setState(() {
      groups.insert(to, groups.removeAt(from));
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('اولویت گروه‌های ترجمه'),
      actions: [
        TextButton(
          onPressed: busy || !loaded ? null : save,
          child: const Text('ذخیره'),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'در هر اثر، ابتدا گروه‌های این فهرست و سپس گروه‌های دیگر به ترتیب تعداد دنبال‌کننده نمایش داده می‌شوند.',
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            ListTile(
              title: Text(error!),
              trailing: !loaded
                  ? TextButton(
                      onPressed: load,
                      child: const Text('تلاش دوباره'),
                    )
                  : null,
            ),
          for (final (i, g) in groups.indexed)
            Card(
              key: ValueKey(g.id),
              child: ListTile(
                title: Text('${persianNumber(i + 1)} · ${g.name}'),
                subtitle: Wrap(
                  children: [
                    IconButton(
                      tooltip: 'اولویت بالاتر',
                      onPressed: busy || i == 0 ? null : () => move(i, i - 1),
                      icon: const Icon(Icons.arrow_upward),
                    ),
                    IconButton(
                      tooltip: 'اولویت پایین‌تر',
                      onPressed: busy || i + 1 == groups.length
                          ? null
                          : () => move(i, i + 1),
                      icon: const Icon(Icons.arrow_downward),
                    ),
                    IconButton(
                      tooltip: 'حذف از اولویت‌ها',
                      onPressed: busy
                          ? null
                          : () => setState(() => groups.removeAt(i)),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ],
                ),
              ),
            ),
          if (loaded)
            OutlinedButton.icon(
              onPressed: busy ? null : add,
              icon: const Icon(Icons.add),
              label: const Text('افزودن گروه'),
            ),
        ],
      ),
    ),
  );
}
