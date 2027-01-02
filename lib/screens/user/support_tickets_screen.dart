import 'package:flutter/material.dart';
import 'package:raven23/design/app_palette.dart';
import 'package:raven23/design/app_tokens.dart';
import 'package:raven23/presentation/session/auth_runtime.dart';
import 'package:raven23/services/support_ticket_service.dart';

import '../../data/sources/laravel_api.dart';

const _supportCategories = <String, String>{
  'account': 'الحساب / Account',
  'billing': 'الفوترة / Billing',
  'playback': 'التشغيل / Playback',
  'downloads': 'التنزيلات / Downloads',
  'subtitles': 'الترجمة / Subtitles',
  'other': 'أخرى / Other',
};

class SupportTicketsScreen extends StatefulWidget {
  const SupportTicketsScreen({super.key, this.api});

  /// Optional injection for tests; production uses the signed-in session.
  final LaravelApi? api;

  @override
  State<SupportTicketsScreen> createState() => _SupportTicketsScreenState();
}

class _SupportTicketsScreenState extends State<SupportTicketsScreen> {
  late final SupportTicketService _service;
  late Future<Map<String, dynamic>> _future;

  @override
  void initState() {
    super.initState();
    final user = AuthRuntime.session.user;
    _service = SupportTicketService(
      widget.api ?? AuthRuntime.session.repository.api,
    );
    _future = user == null
        ? Future<Map<String, dynamic>>.error(
            const FormatException('Sign in to your RAVEN23 account to view support tickets.'),
          )
        : _service.list();
  }

  Future<void> _refresh() async {
    final request = _service.list();
    setState(() => _future = request);
    try {
      await request;
    } catch (_) {
      // FutureBuilder renders the error state.
    }
  }

  String _statusLabel(String status) => switch (status) {
        'open' => 'مفتوحة / Open',
        'in_progress' => 'قيد المعالجة / In progress',
        'waiting_user' => 'بانتظارك / Waiting for you',
        'resolved' => 'تم الحل / Resolved',
        'closed' => 'مغلقة / Closed',
        _ => status,
      };

  Future<void> _newTicket() async {
    final created = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _CreateSupportTicketSheet(service: _service),
    );
    if (created == null || !mounted) return;
    final id = created['id']?.toString() ?? '';
    await _refresh();
    if (id.isNotEmpty && mounted) await _openTicket(id);
  }

  Future<void> _openTicket(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _SupportTicketDetailScreen(service: _service, ticketId: id),
      ),
    );
    if (mounted) await _refresh();
  }

  Map<String, dynamic> _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final signedIn = AuthRuntime.session.user != null;
    return Scaffold(
      appBar: AppBar(title: const Text('تذاكر الدعم / Support')),
      floatingActionButton: signedIn
          ? FloatingActionButton.extended(
              onPressed: _newTicket,
              icon: const Icon(Icons.add_comment_outlined),
              label: const Text('طلب جديد / New request'),
            )
          : null,
      body: !signedIn
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  'تحتاج إلى تسجيل الدخول بحساب RAVEN23 لإرسال طلب دعم.',
                  textAlign: TextAlign.center,
                  style: AppType.body.copyWith(color: palette.mutedText),
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _refresh,
              child: FutureBuilder<Map<String, dynamic>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(24),
                      children: [
                        const SizedBox(height: 64),
                        Icon(Icons.cloud_off_outlined, size: 42, color: palette.mutedText),
                        const SizedBox(height: 12),
                        Text(
                          'تعذر تحميل طلبات الدعم',
                          textAlign: TextAlign.center,
                          style: AppType.sectionHeader.copyWith(color: palette.foreground),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          snapshot.error.toString(),
                          textAlign: TextAlign.center,
                          style: AppType.body.copyWith(color: palette.mutedText),
                        ),
                        TextButton(
                          onPressed: _refresh,
                          child: const Text('إعادة المحاولة / Retry'),
                        ),
                      ],
                    );
                  }
                  final rawItems = snapshot.data?['items'];
                  final items = rawItems is List
                      ? rawItems.whereType<Map>().map(_asMap).toList()
                      : <Map<String, dynamic>>[];
                  if (items.isEmpty) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(24, 70, 24, 120),
                      children: [
                        Icon(Icons.support_agent_outlined, size: 54, color: palette.mutedText),
                        const SizedBox(height: 16),
                        Text(
                          'لا توجد طلبات دعم بعد',
                          textAlign: TextAlign.center,
                          style: AppType.sectionHeader.copyWith(color: palette.foreground),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'أنشئ طلباً عندما تحتاج إلى مساعدة. لن تُرسل سجلات التشغيل أو بيانات التشخيص تلقائياً.',
                          textAlign: TextAlign.center,
                          style: AppType.body.copyWith(color: palette.mutedText),
                        ),
                      ],
                    );
                  }
                  return ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final ticket = items[index];
                      final category = _supportCategories[ticket['category']] ??
                          ticket['category']?.toString() ??
                          '';
                      return Card(
                        child: ListTile(
                          key: ValueKey('support-ticket-${ticket['id']}'),
                          leading: const CircleAvatar(
                            child: Icon(Icons.support_agent_outlined),
                          ),
                          title: Text(
                            ticket['subject']?.toString() ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              '${ticket['reference'] ?? ''} · $category\n${_statusLabel(ticket['status']?.toString() ?? '')}',
                            ),
                          ),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openTicket(ticket['id'].toString()),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
    );
  }
}

class _CreateSupportTicketSheet extends StatefulWidget {
  const _CreateSupportTicketSheet({required this.service});

  final SupportTicketService service;

  @override
  State<_CreateSupportTicketSheet> createState() => _CreateSupportTicketSheetState();
}

class _CreateSupportTicketSheetState extends State<_CreateSupportTicketSheet> {
  final _formKey = GlobalKey<FormState>();
  final _subject = TextEditingController();
  final _message = TextEditingController();
  String _category = 'other';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ticket = await widget.service.create(
        category: _category,
        subject: _subject.text,
        message: _message.text,
      );
      if (mounted) Navigator.of(context).pop(ticket);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        20,
        20,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'طلب دعم جديد / New support request',
                style: AppType.sectionHeader.copyWith(color: palette.foreground),
              ),
              const SizedBox(height: 8),
              Text(
                'لا تكتب كلمة المرور أو رموز الدخول أو بيانات الدفع أو روابط البث. لا تُرفق التشخيصات تلقائياً.',
                style: AppType.body.copyWith(color: palette.mutedText),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'التصنيف / Category'),
                items: [
                  for (final entry in _supportCategories.entries)
                    DropdownMenuItem(value: entry.key, child: Text(entry.value)),
                ],
                onChanged: _busy ? null : (value) => setState(() => _category = value ?? 'other'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _subject,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'الموضوع / Subject'),
                validator: (value) =>
                    (value?.trim().length ?? 0) < 5 ? 'اكتب موضوعاً من 5 أحرف على الأقل.' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _message,
                minLines: 4,
                maxLines: 7,
                maxLength: 4000,
                decoration: const InputDecoration(labelText: 'وصف المشكلة / Message'),
                validator: (value) =>
                    (value?.trim().length ?? 0) < 10 ? 'اكتب وصفاً من 10 أحرف على الأقل.' : null,
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('إرسال الطلب / Submit'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SupportTicketDetailScreen extends StatefulWidget {
  const _SupportTicketDetailScreen({
    required this.service,
    required this.ticketId,
  });

  final SupportTicketService service;
  final String ticketId;

  @override
  State<_SupportTicketDetailScreen> createState() => _SupportTicketDetailScreenState();
}

class _SupportTicketDetailScreenState extends State<_SupportTicketDetailScreen> {
  late Future<Map<String, dynamic>> _future;
  final TextEditingController _reply = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _future = widget.service.detail(widget.ticketId);
  }

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final request = widget.service.detail(widget.ticketId);
    setState(() => _future = request);
    try {
      await request;
    } catch (_) {
      // FutureBuilder renders the error.
    }
  }

  Future<void> _sendReply() async {
    if (_busy || _reply.text.trim().length < 2) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.reply(ticketId: widget.ticketId, message: _reply.text);
      _reply.clear();
      await _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, dynamic> _asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل الطلب / Ticket')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: FutureBuilder<Map<String, dynamic>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(24),
                children: [
                  Text(
                    snapshot.error.toString(),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                  TextButton(
                    onPressed: _refresh,
                    child: const Text('إعادة المحاولة / Retry'),
                  ),
                ],
              );
            }
            final data = snapshot.data ?? const <String, dynamic>{};
            final rawMessages = data['messages'];
            final messages = rawMessages is List
                ? rawMessages.whereType<Map>().map(_asMap).toList()
                : <Map<String, dynamic>>[];
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              children: [
                Text(
                  '${data['reference'] ?? ''} · ${data['subject'] ?? ''}',
                  style: AppType.sectionHeader.copyWith(color: palette.foreground),
                ),
                const SizedBox(height: 6),
                Text(
                  'الحالة: ${data['status'] ?? ''}',
                  style: AppType.body.copyWith(color: palette.mutedText),
                ),
                const SizedBox(height: 14),
                for (final message in messages)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            message['sender_label']?.toString() ?? '',
                            style: TextStyle(
                              color: palette.mutedText,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 7),
                          SelectableText(message['body']?.toString() ?? ''),
                        ],
                      ),
                    ),
                  ),
                if (data['can_reply'] == true) ...[
                  const Divider(),
                  TextField(
                    controller: _reply,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: 4000,
                    decoration: const InputDecoration(labelText: 'رد على الدعم / Reply'),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (_error != null)
                    Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  FilledButton.icon(
                    onPressed: _busy || _reply.text.trim().length < 2 ? null : _sendReply,
                    icon: const Icon(Icons.send),
                    label: const Text('إرسال الرد / Send reply'),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
