import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../common/chat.dart';
import '../patient/booking.dart';
import '../stores/stores.dart';
import 'follow_ups.dart';

class ClinicCategory {
  const ClinicCategory(this.id, this.ar, this.en, this.icon, this.color);
  final String id;
  final String ar;
  final String en;
  final IconData icon;
  final Color color;
}

const clinicCategories = [
  ClinicCategory('NURSING', 'عيادات تمريضية', 'Nursing', Icons.vaccines_rounded, Color(0xFF0277BD)),
  ClinicCategory('COSMETIC', 'تجميل', 'Cosmetic', Icons.face_retouching_natural_rounded, Color(0xFFC2185B)),
  ClinicCategory('LASER', 'ليزر', 'Laser', Icons.flare_rounded, Color(0xFF7B1FA2)),
  ClinicCategory('HAIR_TRANSPLANT', 'زراعة الشعر', 'Hair transplant', Icons.content_cut_rounded, Color(0xFF5D4037)),
  ClinicCategory('SKIN_CARE', 'العناية بالبشرة', 'Skin care', Icons.spa_rounded, Color(0xFFD84315)),
  ClinicCategory('DENTAL', 'أسنان', 'Dental', Icons.medical_services_rounded, Color(0xFF00838F)),
  ClinicCategory('GENERAL', 'عيادات طبية', 'Medical clinics', Icons.local_hospital_rounded, EnkColors.teal),
  ClinicCategory('PHYSIO', 'علاج طبيعي', 'Physiotherapy', Icons.accessibility_new_rounded, Color(0xFF2E7D32)),
  ClinicCategory('MEDICAL_SUPPLY', 'مستلزمات طبية', 'Medical supplies', Icons.inventory_2_rounded, Color(0xFF00695C)),
  ClinicCategory('BABY_STORE', 'حليب الأطفال', 'Baby formula', Icons.child_care_rounded, Color(0xFFD06A95)),
  ClinicCategory('OTHER', 'أخرى', 'Other', Icons.more_horiz_rounded, Color(0xFF546E7A)),
];

ClinicCategory categoryOf(String? id) => clinicCategories.firstWhere((c) => c.id == id, orElse: () => clinicCategories.last);

String audienceLabel(BuildContext context, String? a) => switch (a) {
      'MEN' => tr(context, 'للرجال', 'Men'),
      'WOMEN' => tr(context, 'للنساء', 'Women'),
      _ => tr(context, 'للجميع', 'Everyone'),
    };

Color audienceColor(String? a) => switch (a) { 'MEN' => const Color(0xFF1565C0), 'WOMEN' => const Color(0xFFAD1457), _ => const Color(0xFF546E7A) };

/// Public directory of clinics: nursing (men/women), cosmetic, laser, hair, skin, dental…
class ClinicDirectoryScreen extends StatefulWidget {
  const ClinicDirectoryScreen({super.key, this.category});
  final String? category;
  @override
  State<ClinicDirectoryScreen> createState() => _ClinicDirectoryScreenState();
}

class _ClinicDirectoryScreenState extends State<ClinicDirectoryScreen> {
  String? category;
  String audience = 'ALL';
  String? gov;
  String q = '';
  Key k = UniqueKey();

  @override
  void initState() {
    super.initState();
    category = widget.category;
  }

  void _refresh() => setState(() => k = UniqueKey());

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'دليل العيادات والمراكز', 'Clinics directory'))),
      body: Column(children: [
        SizedBox(
          height: 52,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: ChoiceChip(label: Text(tr(context, 'الكل', 'All')), selected: category == null, onSelected: (_) {
                category = null;
                _refresh();
              }),
            ),
            for (final c in clinicCategories.where((c) => c.id != 'OTHER'))
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  avatar: Icon(c.icon, size: 18, color: category == c.id ? Colors.white : c.color),
                  label: Text(tr(context, c.ar, c.en)),
                  selected: category == c.id,
                  selectedColor: c.color,
                  labelStyle: TextStyle(color: category == c.id ? Colors.white : null),
                  onSelected: (_) {
                    category = c.id;
                    _refresh();
                  },
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Row(children: [
            Expanded(
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 'ALL', label: Text(tr(context, 'الكل', 'All'))),
                  ButtonSegment(value: 'MEN', icon: const Icon(Icons.man_rounded), label: Text(tr(context, 'رجال', 'Men'))),
                  ButtonSegment(value: 'WOMEN', icon: const Icon(Icons.woman_rounded), label: Text(tr(context, 'نساء', 'Women'))),
                ],
                selected: {audience},
                onSelectionChanged: (v) {
                  audience = v.first;
                  _refresh();
                },
              ),
            ),
            const SizedBox(width: 8),
            PopupMenuButton<String?>(
              tooltip: tr(context, 'المحافظة', 'Governorate'),
              icon: Badge(isLabelVisible: gov != null, child: const Icon(Icons.place_outlined)),
              itemBuilder: (_) => [PopupMenuItem(value: null, child: Text(tr(context, 'كل المحافظات', 'All governorates'))), for (final g in governorates) PopupMenuItem(value: g, child: Text(g))],
              onSelected: (v) {
                gov = v;
                _refresh();
              },
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr(context, 'ابحث باسم العيادة أو الخدمة', 'Search clinic or service'), isDense: true),
            onSubmitted: (v) {
              q = v.trim();
              _refresh();
            },
          ),
        ),
        if (gov != null)
          Align(alignment: AlignmentDirectional.centerStart, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: InputChip(label: Text(gov!), onDeleted: () {
            gov = null;
            _refresh();
          }))),
        Expanded(
          child: Loader<Map>(
            key: k,
            load: () async => await api.get('/public/clinics', query: {
              'category': ?category,
              if (audience != 'ALL') 'audience': audience,
              'governorate': ?gov,
              if (q.isNotEmpty) 'q': q,
              'pageSize': '50',
            }) as Map,
            builder: (context, d, reload) {
              final items = (d['items'] as List).cast<Map>();
              if (items.isEmpty) return EmptyState(icon: Icons.search_off_rounded, title: tr(context, 'لا توجد عيادات مطابقة', 'No matching clinics'));
              return RefreshIndicator(
                onRefresh: reload,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [for (final o in items) ClinicCard(o: o)]),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class ClinicCard extends StatelessWidget {
  const ClinicCard({super.key, required this.o});
  final Map o;
  @override
  Widget build(BuildContext context) {
    final c = categoryOf(o['category'] as String?);
    final services = ((o['services'] as List?) ?? []).cast<Map>();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClinicPage(id: o['id'] as String))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: c.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)), child: Icon(c.icon, color: c.color)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${o['nameAr']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                  Text('${tr(context, c.ar, c.en)} · ${o['governorate']} — ${o['city']}', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ]),
              ),
              _Pill(audienceLabel(context, o['audience'] as String?), audienceColor(o['audience'] as String?)),
            ]),
            if (o['bio'] != null) ...[
              const SizedBox(height: 8),
              Text('${o['bio']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
            ],
            if (services.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final s in services.take(4)) _Pill('${s['name']}', c.color, soft: true),
                if (services.length > 4) _Pill('+${services.length - 4}', c.color, soft: true),
              ]),
            ],
            const SizedBox(height: 6),
            Row(children: [
              if (o['hours'] != null) ...[const Icon(Icons.schedule_rounded, size: 15), const SizedBox(width: 4), Expanded(child: Text('${o['hours']}', style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis))] else const Spacer(),
              if (o['chatEnabled'] == true) Icon(Icons.forum_rounded, size: 17, color: c.color),
              if (o['mapsLink'] != null) ...[const SizedBox(width: 8), Icon(Icons.map_rounded, size: 17, color: c.color)],
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color, {this.soft = false});
  final String text;
  final Color color;
  final bool soft;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: soft ? 0.08 : 0.14), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
      );
}

/// One clinic: intro, services and prices, hours, map, call, WhatsApp, chat and its doctors.
class ClinicPage extends StatelessWidget {
  const ClinicPage({super.key, required this.id});
  final String id;

  Future<void> _chat(BuildContext context, Map o) async {
    final session = context.read<Session>();
    if (!session.signedIn) return toast(context, tr(context, 'ادخل إلى التطبيق أولًا لتراسل العيادة', 'Sign in to message the clinic'), error: true);
    final c = await guard(context, () => session.api.post('/clinics/${o['id']}/chat'));
    if (c == null || !context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(conversationId: (c as Map)['id'] as String, title: '${o['nameAr']}')));
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Scaffold(
      body: Loader<Map>(
        load: () async => await api.get('/public/clinics/$id') as Map,
        builder: (context, o, reload) {
          final c = categoryOf(o['category'] as String?);
          final services = ((o['services'] as List?) ?? []).cast<Map>();
          final doctors = ((o['doctors'] as List?) ?? []).cast<Map>();
          final wa = o['whatsapp'] as String?;
          final phone = o['phone'] as String?;
          return CustomScrollView(slivers: [
            SliverAppBar(
              pinned: true,
              expandedHeight: 170,
              backgroundColor: c.color,
              foregroundColor: Colors.white,
              flexibleSpace: FlexibleSpaceBar(
                titlePadding: const EdgeInsetsDirectional.only(start: 56, end: 16, bottom: 14),
                title: Text('${o['nameAr']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 17)),
                background: Container(
                  decoration: BoxDecoration(gradient: LinearGradient(colors: [c.color, Color.lerp(c.color, Colors.black, 0.35)!], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd)),
                  child: Align(alignment: AlignmentDirectional.topEnd, child: Padding(padding: const EdgeInsets.fromLTRB(24, 40, 24, 0), child: Icon(c.icon, size: 64, color: Colors.white24))),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        _Pill(tr(context, c.ar, c.en), c.color),
                        _Pill(audienceLabel(context, o['audience'] as String?), audienceColor(o['audience'] as String?)),
                        _Pill('${o['governorate']} — ${o['city']}', const Color(0xFF546E7A)),
                      ]),
                      const SizedBox(height: 12),
                      // Contact actions
                      Row(children: [
                        Expanded(child: _Action(Icons.call_rounded, tr(context, 'اتصال', 'Call'), EnkColors.lapis, phone == null ? null : () => openExternal(context, 'tel:$phone'))),
                        Expanded(child: _Action(Icons.chat_rounded, tr(context, 'واتساب', 'WhatsApp'), const Color(0xFF128C4A), wa == null ? null : () => openExternal(context, 'https://wa.me/${wa.replaceAll(RegExp(r'\D'), '')}?text=${Uri.encodeComponent('مرحبًا، أودّ الاستفسار عن خدماتكم (عبر Enkidu IQ)')}'))),
                        Expanded(child: _Action(Icons.forum_rounded, tr(context, 'دردشة', 'Chat'), c.color, o['chatEnabled'] == true ? () => _chat(context, o) : null)),
                        Expanded(child: _Action(Icons.map_rounded, tr(context, 'الموقع', 'Map'), const Color(0xFFD84315), o['mapsLink'] == null ? null : () => openExternal(context, o['mapsLink'] as String))),
                      ]),
                      if (o['bio'] != null)
                        Section(title: tr(context, 'نبذة تعريفية', 'About'), child: Text('${o['bio']}', style: const TextStyle(height: 1.6))),
                      Section(
                        title: tr(context, 'معلومات التواصل', 'Contact'),
                        child: Column(children: [
                          if (o['hours'] != null) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.schedule_rounded), title: Text('${o['hours']}')),
                          if (o['address'] != null) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.place_rounded), title: Text('${o['address']}'), subtitle: Text('${o['governorate']} — ${o['city']}${o['landmark'] != null ? ' · ${tr(context, 'قرب', 'near')} ${o['landmark']}' : ''}')),
                          if (phone != null) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.phone_iphone_rounded), title: Text(phone, textDirection: TextDirection.ltr, textAlign: TextAlign.start)),
                        ]),
                      ),
                      if (isStore(o)) StoreCatalogue(store: o, color: c.color),
                      if (services.isNotEmpty)
                        Section(
                          title: isStore(o) ? tr(context, 'التوصيل والاستلام', 'Delivery & pickup') : tr(context, 'الخدمات والأسعار', 'Services & prices'),
                          child: Column(children: [
                            for (final s in services)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 7),
                                child: Row(children: [
                                  Icon(Icons.check_circle_rounded, size: 18, color: c.color),
                                  const SizedBox(width: 10),
                                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w600)), if (s['note'] != null) Text('${s['note']}', style: const TextStyle(fontSize: 12))])),
                                  Text(
                                    s['priceIqd'] == null ? tr(context, 'حسب الحالة', 'Varies') : (s['priceIqd'] == 0 ? tr(context, 'مجانًا', 'Free') : fmtIqd(s['priceIqd'])),
                                    style: TextStyle(fontWeight: FontWeight.w700, color: c.color),
                                  ),
                                ]),
                              ),
                          ]),
                        ),
                      if (doctors.isNotEmpty)
                        Section(
                          title: tr(context, 'الأطباء والحجز', 'Doctors & booking'),
                          child: Column(children: [
                            for (final d in doctors)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: CircleAvatar(backgroundColor: c.color.withValues(alpha: 0.12), child: Icon(Icons.person_rounded, color: c.color)),
                                title: Text('${d['fullNameAr']}'),
                                subtitle: Text('${d['specialty'] ?? ''}${d['consultationFeeIqd'] != null ? ' · ${fmtIqd(d['consultationFeeIqd'])}' : ''}'),
                                trailing: FilledButton.tonal(
                                  onPressed: () {
                                    if (!context.read<Session>().signedIn) return toast(context, tr(context, 'ادخل إلى التطبيق أولًا للحجز', 'Sign in to book'), error: true);
                                    Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorDetail(userId: d['userId'] as String)));
                                  },
                                  child: Text(tr(context, 'احجز', 'Book')),
                                ),
                              ),
                          ]),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action(this.icon, this.label, this.color, this.onTap);
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: (on ? color : Colors.grey).withValues(alpha: on ? 0.1 : 0.06),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(children: [
              Icon(icon, color: on ? color : Colors.grey),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: on ? color : Colors.grey)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Owner's editor for the clinic's public profile.
class ClinicProfileEditor extends StatefulWidget {
  const ClinicProfileEditor({super.key, required this.orgId});
  final String orgId;
  @override
  State<ClinicProfileEditor> createState() => _ClinicProfileEditorState();
}

class _ClinicProfileEditorState extends State<ClinicProfileEditor> {
  Map? data;
  String category = 'GENERAL';
  String audience = 'ALL';
  bool chat = true;
  String? contact;
  final landmark = TextEditingController();
  final bio = TextEditingController(), hours = TextEditingController(), phone = TextEditingController(), wa = TextEditingController(), address = TextEditingController(), map = TextEditingController(), lat = TextEditingController(), lng = TextEditingController();
  List<Map<String, dynamic>> services = [];
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await guard(context, () => context.read<Session>().api.get('/orgs/${widget.orgId}/profile'));
    if (d == null || !mounted) return;
    final o = d as Map;
    setState(() {
      data = o;
      category = (o['category'] as String?) ?? (isStore(o) ? o['type'] as String : 'GENERAL');
      audience = (o['audience'] as String?) ?? 'ALL';
      chat = o['chatEnabled'] == true;
      contact = o['chatContactUserId'] as String?;
      bio.text = '${o['bio'] ?? ''}';
      hours.text = '${o['hours'] ?? ''}';
      phone.text = '${o['phone'] ?? ''}';
      wa.text = '${o['whatsapp'] ?? ''}';
      address.text = '${o['address'] ?? ''}';
      landmark.text = '${o['landmark'] ?? ''}';
      map.text = '${o['mapUrl'] ?? ''}';
      lat.text = o['latitude'] == null ? '' : '${o['latitude']}';
      lng.text = o['longitude'] == null ? '' : '${o['longitude']}';
      services = ((o['services'] as List?) ?? []).map((s) => (s as Map).cast<String, dynamic>()).toList();
    });
  }

  Future<void> _useMyLocation() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (mounted) toast(context, tr(context, 'اسمح للتطبيق بالوصول إلى الموقع من الإعدادات', 'Allow location access in settings'), error: true);
        return;
      }
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
      if (!mounted) return;
      setState(() {
        lat.text = pos.latitude.toStringAsFixed(6);
        lng.text = pos.longitude.toStringAsFixed(6);
      });
      toast(context, tr(context, 'حُدّد الموقع بدقة ${pos.accuracy.round()} متر', 'Located (±${pos.accuracy.round()} m)'));
    } catch (_) {
      if (mounted) toast(context, tr(context, 'تعذّر تحديد الموقع. شغّل GPS وحاول مجددًا', 'Could not get location — turn on GPS'), error: true);
    }
  }

  Future<void> _addService([int? index]) async {
    final s = index == null ? <String, dynamic>{} : services[index];
    final name = TextEditingController(text: '${s['name'] ?? ''}');
    final price = TextEditingController(text: s['priceIqd'] == null ? '' : '${s['priceIqd']}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr(c, 'خدمة', 'Service')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr(c, 'اسم الخدمة', 'Service name'))),
          TextField(controller: price, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(c, 'السعر بالدينار (اتركه فارغًا: حسب الحالة، 0: مجانًا)', 'Price IQD (blank = varies)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(c, 'إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'حفظ', 'Save'))),
        ],
      ),
    );
    if (ok != true || name.text.trim().length < 2) return;
    final v = {'name': name.text.trim(), 'priceIqd': int.tryParse(price.text.trim())};
    setState(() => index == null ? services.add(v) : services[index] = v);
  }

  Future<void> _save() async {
    setState(() => busy = true);
    final body = {
      'category': category,
      'audience': audience,
      'bio': bio.text.trim(),
      'hours': hours.text.trim(),
      if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim(),
      if (wa.text.trim().isNotEmpty) 'whatsapp': wa.text.trim(),
      'address': address.text.trim(),
      if (landmark.text.trim().isNotEmpty) 'landmark': landmark.text.trim(),
      if (map.text.trim().isNotEmpty) 'mapUrl': map.text.trim(),
      if (double.tryParse(lat.text.trim()) != null) 'latitude': double.parse(lat.text.trim()),
      if (double.tryParse(lng.text.trim()) != null) 'longitude': double.parse(lng.text.trim()),
      'services': [for (final s in services) {'name': s['name'], if (s['priceIqd'] != null) 'priceIqd': s['priceIqd']}],
      'chatEnabled': chat,
      'chatContactUserId': ?contact,
    };
    final r = await guard(context, () => context.read<Session>().api.put('/orgs/${widget.orgId}/profile', body), success: tr(context, 'نُشر الملف التعريفي', 'Profile published'));
    if (!mounted) return;
    setState(() => busy = false);
    if (r != null) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final members = ((data?['members'] as List?) ?? []).cast<Map>();
    final uniq = {for (final m in members) m['userId'] as String: m};
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الملف التعريفي العام', 'Public profile'))),
      body: data == null
          ? const Padding(padding: EdgeInsets.all(16), child: Skeleton())
          : PageBody(maxWidth: 760, children: [
              Section(
                title: tr(context, 'نوع المنشأة ومن تخدم', 'Kind & audience'),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final c in clinicCategories.where((c) => isStore(data!) ? c.id == data!['type'] : !storeTypes.contains(c.id)))
                      ChoiceChip(avatar: Icon(c.icon, size: 18), label: Text(tr(context, c.ar, c.en)), selected: category == c.id, onSelected: (_) => setState(() => category = c.id)),
                  ]),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'ALL', label: Text(tr(context, 'الجميع', 'Everyone'))),
                      ButtonSegment(value: 'MEN', label: Text(tr(context, 'رجال', 'Men'))),
                      ButtonSegment(value: 'WOMEN', label: Text(tr(context, 'نساء', 'Women'))),
                    ],
                    selected: {audience},
                    onSelectionChanged: (v) => setState(() => audience = v.first),
                  ),
                ]),
              ),
              Section(
                title: tr(context, 'النبذة والمواعيد', 'About & hours'),
                child: Column(children: [
                  TextField(controller: bio, maxLines: 4, maxLength: 1500, decoration: InputDecoration(labelText: tr(context, 'نبذة تعريفية عن العيادة', 'About the clinic'))),
                  TextField(controller: hours, decoration: InputDecoration(labelText: tr(context, 'أوقات الدوام', 'Opening hours'), hintText: tr(context, 'السبت–الخميس ٤–٩ مساءً', 'Sat–Thu 4–9 pm'))),
                ]),
              ),
              Section(
                title: tr(context, 'التواصل والموقع', 'Contact & location'),
                child: Column(children: [
                  TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'رقم الموبايل', 'Mobile'), prefixIcon: const Icon(Icons.call_rounded))),
                  TextField(controller: wa, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'رقم واتساب', 'WhatsApp'), prefixIcon: const Icon(Icons.chat_rounded))),
                  TextField(controller: address, decoration: InputDecoration(labelText: tr(context, 'العنوان', 'Address'), prefixIcon: const Icon(Icons.place_rounded))),
                  TextField(controller: landmark, decoration: InputDecoration(labelText: tr(context, 'أقرب نقطة دالة', 'Nearest landmark'), prefixIcon: const Icon(Icons.flag_outlined))),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.my_location_rounded),
                    label: Text(tr(context, 'استخدم موقعي الحالي (وأنا داخل العيادة)', 'Use my current location')),
                    onPressed: _useMyLocation,
                  ),
                  TextField(controller: map, keyboardType: TextInputType.url, decoration: InputDecoration(labelText: tr(context, 'رابط الموقع من خرائط Google', 'Google Maps link'), prefixIcon: const Icon(Icons.map_rounded))),
                  Row(children: [
                    Expanded(child: TextField(controller: lat, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: InputDecoration(labelText: tr(context, 'خط العرض (اختياري)', 'Latitude')))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: lng, keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true), decoration: InputDecoration(labelText: tr(context, 'خط الطول (اختياري)', 'Longitude')))),
                  ]),
                ]),
              ),
              Section(
                title: tr(context, 'الخدمات', 'Services'),
                trailing: IconButton.filledTonal(icon: const Icon(Icons.add), onPressed: _addService),
                child: services.isEmpty
                    ? Text(tr(context, 'أضف الخدمات التي تقدمها العيادة وأسعارها', 'Add your services and prices'))
                    : Column(children: [
                        for (final (i, s) in services.indexed)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('${s['name']}'),
                            subtitle: Text(s['priceIqd'] == null ? tr(context, 'حسب الحالة', 'Varies') : fmtIqd(s['priceIqd'])),
                            onTap: () => _addService(i),
                            trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => services.removeAt(i))),
                          ),
                      ]),
              ),
              Section(
                title: tr(context, 'الدردشة مع المراجعين', 'Chat with patients'),
                child: Column(children: [
                  SwitchListTile(contentPadding: EdgeInsets.zero, value: chat, onChanged: (v) => setState(() => chat = v), title: Text(tr(context, 'استقبال رسائل الاستفسار', 'Accept enquiries'))),
                  if (chat && uniq.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue: uniq.containsKey(contact) ? contact : null,
                      decoration: InputDecoration(labelText: tr(context, 'من يرد على الرسائل', 'Who answers')),
                      items: [for (final m in uniq.values) DropdownMenuItem(value: m['userId'] as String, child: Text('${m['fullNameAr']}'))],
                      onChanged: (v) => setState(() => contact = v),
                    ),
                ]),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.publish_rounded),
                label: Text(tr(context, 'نشر في دليل العيادات', 'Publish to directory')),
                onPressed: busy ? null : _save,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.visibility_outlined),
                label: Text(tr(context, 'معاينة صفحة العيادة', 'Preview page')),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClinicPage(id: widget.orgId))),
              ),
            ]),
    );
  }
}
