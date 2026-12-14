import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../doctor/clinic_modules.dart';
import 'dicom.dart';

const imagingBlue = Color(0xFF0277BD);

/// Window presets (centre / width) used by radiologists.
const _presets = <String, List<double>>{
  'دماغ': [40, 80],
  'أنسجة رخوة': [50, 350],
  'رئة': [-600, 1500],
  'عظم': [400, 1800],
};

/// Full-screen study viewer: DICOM (CT, MRI, X-ray) with window/level, zoom and invert;
/// JPG/PNG images with zoom; PDF reports.
class StudyViewer extends StatefulWidget {
  const StudyViewer({super.key, required this.docs, this.initial = 0, this.title});
  final List<Map<String, dynamic>> docs; // { fileId, title }
  final int initial;
  final String? title;
  @override
  State<StudyViewer> createState() => _StudyViewerState();
}

class _StudyViewerState extends State<StudyViewer> {
  late int index = widget.initial;
  final cache = <String, Uint8List>{};

  Future<Uint8List> _bytes(String id) async => cache[id] ??= await context.read<Session>().api.download(id);

  @override
  Widget build(BuildContext context) {
    final d = widget.docs[index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${d['title'] ?? widget.title ?? ''}', style: const TextStyle(fontSize: 15, color: Colors.white)),
        actions: [if (widget.docs.length > 1) Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('${index + 1}/${widget.docs.length}', style: const TextStyle(color: Colors.white70))))],
      ),
      body: FutureBuilder<Uint8List>(
        key: ValueKey(d['fileId']),
        future: _bytes(d['fileId'] as String),
        builder: (context, snap) {
          if (snap.hasError) return _msg(tr(context, 'تعذّر تحميل الملف', 'Could not load the file'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator(color: Colors.white));
          final b = snap.data!;
          if (looksLikeDicom(b)) return _DicomPane(bytes: b);
          if (b.length > 4 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46) {
            return Theme(data: ThemeData.light(), child: PdfPreview(build: (_) async => b, canChangeOrientation: false, canChangePageFormat: false, canDebug: false));
          }
          return InteractiveViewer(maxScale: 8, child: Center(child: Image.memory(b, errorBuilder: (_, _, _) => _msg(tr(context, 'صيغة غير مدعومة', 'Unsupported format')))));
        },
      ),
      bottomNavigationBar: widget.docs.length < 2
          ? null
          : SafeArea(
              child: SizedBox(
                height: 54,
                child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(8), children: [
                  for (var i = 0; i < widget.docs.length; i++)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ChoiceChip(label: Text('${widget.docs[i]['title'] ?? i + 1}', overflow: TextOverflow.ellipsis), selected: i == index, onSelected: (_) => setState(() => index = i)),
                    ),
                ]),
              ),
            ),
    );
  }

  Widget _msg(String t) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(t, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))));
}

class _DicomPane extends StatefulWidget {
  const _DicomPane({required this.bytes});
  final Uint8List bytes;
  @override
  State<_DicomPane> createState() => _DicomPaneState();
}

class _DicomPaneState extends State<_DicomPane> {
  DicomImage? img;
  String? error;
  late double center, width;
  bool invert = false;
  ui.Image? frame;
  bool dragMode = false;

  @override
  void initState() {
    super.initState();
    try {
      img = decodeDicom(widget.bytes);
      center = img!.windowCenter;
      width = img!.windowWidth;
      _render();
    } on DicomException catch (e) {
      error = e.code;
    }
  }

  void _render() {
    final i = img!;
    final rgba = i.render(center: center, width: width, invert: invert);
    ui.decodeImageFromPixels(rgba, i.cols, i.rows, ui.PixelFormat.rgba8888, (im) {
      if (mounted) setState(() => frame = im);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      final t = switch (error) {
        'COMPRESSED' => tr(context, 'هذه الصورة مضغوطة بصيغة لا يعرضها التطبيق بعد. يمكن تنزيلها وفتحها ببرنامج عرض DICOM.', 'Compressed DICOM is not viewable yet.'),
        'UNSUPPORTED' => tr(context, 'صيغة DICOM ملوّنة أو غير مدعومة للعرض.', 'Unsupported DICOM layout.'),
        _ => tr(context, 'الملف تالف أو ناقص.', 'The file is damaged.'),
      };
      return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(t, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))));
    }
    final i = img!;
    return Column(children: [
      Expanded(
        child: GestureDetector(
          // Drag horizontally for width (contrast), vertically for centre (brightness).
          onPanUpdate: dragMode
              ? (d) {
                  width = (width + d.delta.dx * width / 200).clamp(1, 10000);
                  center = center - d.delta.dy * width / 200;
                  _render();
                }
              : null,
          child: InteractiveViewer(
            panEnabled: !dragMode,
            scaleEnabled: !dragMode,
            maxScale: 10,
            child: Center(child: frame == null ? const CircularProgressIndicator(color: Colors.white) : AspectRatio(aspectRatio: i.cols / i.rows, child: RawImage(image: frame, fit: BoxFit.contain, filterQuality: FilterQuality.medium))),
          ),
        ),
      ),
      Container(
        color: const Color(0xFF111418),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            '${i.modality ?? 'DICOM'} · ${i.cols}×${i.rows} · W ${width.round()} / L ${center.round()}${i.description != null ? ' · ${i.description}' : ''}',
            textDirection: TextDirection.ltr,
            style: const TextStyle(color: Colors.white60, fontSize: 11.5),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              FilterChip(
                avatar: Icon(dragMode ? Icons.contrast_rounded : Icons.zoom_in_rounded, size: 18),
                label: Text(dragMode ? tr(context, 'اسحب لضبط التباين', 'Drag: window') : tr(context, 'تكبير وتحريك', 'Zoom & pan')),
                selected: dragMode,
                onSelected: (v) => setState(() => dragMode = v),
              ),
              const SizedBox(width: 6),
              if (i.modality == 'CT')
                for (final p in _presets.entries)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ActionChip(label: Text(p.key), onPressed: () {
                      center = p.value[0];
                      width = p.value[1];
                      _render();
                    }),
                  ),
              ActionChip(label: Text(tr(context, 'افتراضي', 'Reset')), onPressed: () {
                center = i.windowCenter;
                width = i.windowWidth;
                _render();
              }),
              const SizedBox(width: 6),
              FilterChip(label: Text(tr(context, 'عكس الألوان', 'Invert')), selected: invert, onSelected: (v) {
                invert = v;
                _render();
              }),
            ]),
          ),
        ]),
      ),
    ]);
  }
}

/// Opens the images attached to an investigation order.
Future<void> openOrderStudy(BuildContext context, String patientId, Map<String, dynamic> order) async {
  final api = context.read<Session>().api;
  final ids = ((order['documentIds'] as List?) ?? const []).cast<String>();
  final docs = await guard(context, () async => (await api.get('/patients/$patientId/documents') as List).cast<Map<String, dynamic>>());
  if (docs == null || !context.mounted) return;
  final chosen = docs.where((d) => ids.contains(d['id'])).toList();
  if (chosen.isEmpty) return toast(context, tr(context, 'لا صور مرفقة بعد', 'No images yet'), error: true);
  await Navigator.push(context, MaterialPageRoute(builder: (_) => StudyViewer(docs: chosen, title: '${order['name']}')));
}

/// Sends a lab or imaging order straight to a centre.
Future<void> sendToCentre(BuildContext context, String patientId, String orgId, Future<void> Function() onDone) async {
  final api = context.read<Session>().api;
  String kind = 'RADIOLOGY';
  bool urgent = false;
  String? centre;
  final name = TextEditingController();
  final notes = TextEditingController();
  const quick = {
    'LAB': ['CBC', 'السكر التراكمي HbA1c', 'دهون الدم', 'وظائف الكلى', 'وظائف الكبد', 'TSH', 'فيتامين D'],
    'RADIOLOGY': ['مفراس الرأس CT', 'رنين الدماغ MRI', 'رنين الفقرات القطنية', 'مفراس الصدر', 'أشعة صدر', 'رنين الركبة'],
    'ULTRASOUND': ['سونار البطن', 'سونار الحوض', 'دوبلر الأطراف'],
  };
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(c).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr(c, 'إرسال طلب إلى مختبر أو مركز أشعة', 'Send to a lab or imaging centre'), style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'RADIOLOGY', icon: const Icon(Icons.radar_rounded), label: Text(tr(c, 'أشعة/رنين/مفراس', 'Imaging'))),
                ButtonSegment(value: 'ULTRASOUND', icon: const Icon(Icons.monitor_heart_outlined), label: Text(tr(c, 'سونار', 'US'))),
                ButtonSegment(value: 'LAB', icon: const Icon(Icons.biotech_rounded), label: Text(tr(c, 'تحليل', 'Lab'))),
              ],
              selected: {kind},
              onSelectionChanged: (v) => set(() {
                kind = v.first;
                centre = null;
              }),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [for (final q in quick[kind]!) ActionChip(label: Text(q), onPressed: () => set(() => name.text = q))]),
            TextField(controller: name, decoration: InputDecoration(labelText: tr(c, 'الفحص المطلوب', 'Test'))),
            TextField(controller: notes, maxLines: 2, decoration: InputDecoration(labelText: tr(c, 'معلومات سريرية للمركز (اختياري)', 'Clinical notes (optional)'))),
            const SizedBox(height: 10),
            FutureBuilder<dynamic>(
              future: api.get('/investigations/centres', query: {'kind': kind == 'LAB' ? 'LAB' : 'RADIOLOGY'}),
              builder: (c, snap) {
                final list = ((snap.data as List?) ?? const []).cast<Map>();
                return DropdownButtonFormField<String>(
                  key: ValueKey(kind),
                  initialValue: centre,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr(c, 'المركز', 'Centre'), prefixIcon: const Icon(Icons.local_hospital_outlined)),
                  items: [for (final o in list) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']} — ${o['city'] ?? o['governorate']}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => set(() => centre = v),
                );
              },
            ),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr(c, 'عاجل', 'Urgent')), value: urgent, onChanged: (v) => set(() => urgent = v)),
            Text(tr(c, 'يصل الطلب إلى المركز فورًا مع صلاحية الاطلاع على ملف المريض 30 يومًا، وتعود الصور والتقرير إلى ملفه تلقائيًّا.', 'The centre is alerted instantly; images and the report come back to this chart.'), style: Theme.of(c).textTheme.bodySmall),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              icon: const Icon(Icons.send_rounded),
              label: Text(tr(c, 'إرسال الآن', 'Send now')),
              onPressed: () {
                if (name.text.trim().length < 2 || centre == null) return toast(c, tr(c, 'اختر الفحص والمركز', 'Choose a test and a centre'), error: true);
                Navigator.pop(c, true);
              },
            ),
          ]),
        ),
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await guard(
    context,
    () => api.post('/patients/$patientId/investigations', {'orgId': orgId, 'kind': kind, 'name': name.text.trim(), 'urgent': urgent, 'targetOrgId': centre, if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim()}),
    success: tr(context, 'وصل الطلب إلى المركز', 'Sent to the centre'),
  );
  await onDone();
}

/// For lab and imaging centres: orders sent to them, with result upload.
class CentreInbox extends StatefulWidget {
  const CentreInbox({super.key, required this.orgId});
  final String orgId;
  @override
  State<CentreInbox> createState() => _CentreInboxState();
}

class _CentreInboxState extends State<CentreInbox> {
  String filter = 'open';
  Key k = UniqueKey();
  Timer? poll;

  @override
  void initState() {
    super.initState();
    poll = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => k = UniqueKey());
    });
  }

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<String>(
        segments: [ButtonSegment(value: 'open', label: Text(tr(context, 'طلبات واردة', 'Incoming'))), ButtonSegment(value: 'done', label: Text(tr(context, 'منجزة', 'Done')))],
        selected: {filter},
        onSelectionChanged: (v) => setState(() {
          filter = v.first;
          k = UniqueKey();
        }),
      ),
      const SizedBox(height: 8),
      Loader<List>(
        key: k,
        load: () async => await api.get('/orgs/${widget.orgId}/incoming-investigations', query: {'status': filter}) as List,
        builder: (context, list, reload) {
          if (list.isEmpty) return EmptyState(icon: Icons.inbox_rounded, title: tr(context, 'لا طلبات هنا', 'Nothing here'));
          return Column(children: [
            for (final o in list.cast<Map<String, dynamic>>())
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Icon(investigationIcon(o['kind'] as String), color: imagingBlue),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${o['name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                      if (o['urgent'] == true) Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: EnkColors.warning.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)), child: Text(tr(context, 'عاجل', 'Urgent'), style: const TextStyle(color: EnkColors.warning, fontWeight: FontWeight.w700, fontSize: 12))),
                      const SizedBox(width: 6),
                      InvestigationStatusPill(o['status'] as String),
                    ]),
                    const SizedBox(height: 6),
                    Text('${(o['patient'] as Map?)?['firstNameAr'] ?? ''} ${(o['patient'] as Map?)?['lastNameAr'] ?? ''} · ${(o['patient'] as Map?)?['enkiduId'] ?? ''}'),
                    Text('${o['doctorName'] ?? ''} — ${o['clinicName'] ?? ''} · ${fmtDate(context, o['createdAt'])}', style: Theme.of(context).textTheme.bodySmall),
                    if (o['notes'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${tr(context, 'ملاحظة الطبيب', 'Doctor note')}: ${o['notes']}', style: const TextStyle(fontSize: 13))),
                    if (filter == 'open') ...[
                      const SizedBox(height: 8),
                      Row(children: [
                        if (o['status'] == 'ORDERED')
                          OutlinedButton(onPressed: () async {
                            await guard(context, () => api.patch('/investigations/${o['id']}', {'status': 'IN_PROGRESS'}));
                            await reload();
                          }, child: Text(tr(context, 'بدء الفحص', 'Start'))),
                        const Spacer(),
                        FilledButton.icon(icon: const Icon(Icons.upload_rounded), label: Text(tr(context, 'رفع النتيجة والصور', 'Upload result')), onPressed: () async {
                          await uploadResults(context, o);
                          await reload();
                        }),
                      ]),
                    ] else if (((o['documentIds'] as List?) ?? const []).isNotEmpty)
                      Align(alignment: AlignmentDirectional.centerEnd, child: TextButton.icon(icon: const Icon(Icons.image_outlined), label: Text(tr(context, 'عرض الصور', 'View images')), onPressed: () => openOrderStudy(context, o['patientId'] as String, o))),
                  ]),
                ),
              ),
          ]);
        },
      ),
    ]);
  }

  Future<void> uploadResults(BuildContext context, Map<String, dynamic> o) async {
    final api = context.read<Session>().api;
    final summary = TextEditingController(text: '${o['resultSummary'] ?? ''}');
    final picked = <PlatformFile>[];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(c, 'نتيجة: ${o['name']}', 'Result: ${o['name']}')),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(controller: summary, maxLines: 4, decoration: InputDecoration(labelText: tr(c, 'التقرير / القراءة', 'Report / reading'))),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: Text(picked.isEmpty ? tr(c, 'إرفاق صور DICOM أو JPG أو تقرير PDF', 'Attach DICOM / JPG / PDF') : tr(c, '${picked.length} ملف — إضافة', '${picked.length} files — add')),
                onPressed: () async {
                  final r = await FilePicker.pickFiles(type: FileType.any);
                  set(() => picked.addAll(r));
                },
              ),
              for (final f in picked) Text('• ${f.name}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              Text(tr(c, 'كل ملف حتى 15 ميغابايت. لصور المفراس والرنين أرفق الشرائح المهمة.', 'Up to 15 MB per file; attach key slices.'), style: Theme.of(c).textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(c, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'إرسال للطبيب', 'Send to doctor'))),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final docIds = <String>[];
    for (final f in picked) {
      final bytes = await f.readAsBytes();
      if (!context.mounted) return;
      final up = await guard(context, () => api.upload('MEDICAL_DOCUMENT', bytes, f.name));
      if (up == null || !context.mounted) return;
      final isDicom = up['mimeType'] == 'application/dicom' || up['mimeType'].toString().startsWith('image/');
      final doc = await guard(context, () => api.post('/patients/${o['patientId']}/documents', {
            'fileId': up['id'],
            'kind': o['kind'] == 'LAB' ? 'LAB_REPORT' : (isDicom ? 'RADIOLOGY_IMAGE' : 'RADIOLOGY_REPORT'),
            'title': '${o['name']} — ${f.name}',
            'orgId': widget.orgId,
          }));
      if (doc == null) return;
      docIds.add((doc as Map)['id'] as String);
    }
    if (!context.mounted) return;
    await guard(
      context,
      () => api.patch('/investigations/${o['id']}', {if (summary.text.trim().isNotEmpty) 'resultSummary': summary.text.trim(), if (docIds.isNotEmpty) 'documentIds': docIds, 'status': 'RESULT_READY'}),
      success: tr(context, 'وصلت النتيجة إلى الطبيب', 'Result sent'),
    );
  }
}
