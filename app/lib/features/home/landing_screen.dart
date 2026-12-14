import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/tooth_icon.dart';
import '../../core/ui.dart';
import '../clinic/directory.dart';

/// Visual metadata for each trial persona.
class PersonaInfo {
  const PersonaInfo(this.ar, this.en, this.descAr, this.descEn, this.icon, this.color, {this.tooth = false});
  final String ar, en, descAr, descEn;
  final IconData icon;
  final Color color;
  final bool tooth;
}

Widget personaGlyph(PersonaInfo i, double size) => i.tooth ? ToothIcon(size: size, color: i.color) : Icon(i.icon, color: i.color, size: size);

const personaInfo = <String, PersonaInfo>{
  'patient': PersonaInfo('مريض', 'Patient', 'بطاقتك الصحية، مواعيدك، وصفاتك، وتذكير الدواء', 'Health card, appointments, prescriptions, reminders', Icons.favorite_rounded, Color(0xFFE2557A)),
  'doctor': PersonaInfo('طبيب', 'Doctor', 'عيادة بواجهتين: الطبيب والسكرتير، لكلٍّ رمزه السري', 'One clinic, two sides: doctor and secretary, each with a PIN', Icons.medical_services_rounded, EnkColors.teal),
  'dentist': PersonaInfo('طبيب أسنان', 'Dentist', 'مخطط الأسنان التفاعلي، كراسي العيادة، خطط العلاج والأقساط', 'Interactive tooth chart, chairs, treatment plans and instalments', Icons.sentiment_satisfied_alt_rounded, Color(0xFF00897B), tooth: true),
  'pharmacist': PersonaInfo('صيدلية', 'Pharmacy', 'استلام الوصفات الإلكترونية وصرفها', 'Receive and dispense e-prescriptions', Icons.local_pharmacy_rounded, Color(0xFF2E7D32)),
  'donor': PersonaInfo('متبرع بالدم', 'Blood donor', 'نداءات الاستغاثة القريبة، بطاقة المتبرع، وأنا جاهز للتبرع', 'Nearby emergency calls, donor card, pledge to donate', Icons.bloodtype_rounded, Color(0xFFC9567F)),
  'bloodbank': PersonaInfo('مصرف الدم والمستشفى', 'Blood bank staff', 'إطلاق نداء عاجل، المستجيبون، ومخزون الفصائل', 'Launch calls, responders, stock per type', Icons.local_hospital_rounded, Color(0xFF8E1B1B)),
  'clinicowner': PersonaInfo('عيادة تجميل أو تمريض', 'Beauty / nursing clinic', 'صفحة العيادة: نبذة، خدمات وأسعار، موقع، واتساب ودردشة', 'Clinic page: about, services, map, WhatsApp and chat', Icons.spa_rounded, Color(0xFFC2185B)),
  'storeowner': PersonaInfo('مستلزمات طبية وحليب أطفال', 'Supplies & formula shop', 'المنتجات والأسعار والتوفر، والطلبات من المرضى والعيادات', 'Products, prices and orders from patients and clinics', Icons.inventory_2_rounded, Color(0xFF00695C)),
  'receptionist': PersonaInfo('استقبال العيادة', 'Clinic reception', 'الحجوزات والطابور والمراجعون بدون حجز، بلا ملفات طبية', 'Bookings, queue and walk-ins — no medical records', Icons.event_available_rounded, Color(0xFF6D4CC2)),
  'labTech': PersonaInfo('مختبر وأشعة', 'Lab & imaging', 'إرفاق نتائج التحاليل والصور بسجل المريض', 'Attach results and images to the record', Icons.biotech_rounded, Color(0xFF0277BD)),
  'partner2': PersonaInfo('إدارة المنصة', 'Platform admin', 'توثيق الأطباء والمنشآت والإحصاءات', 'Verify doctors and organisations, statistics', Icons.admin_panel_settings_rounded, EnkColors.lapis),
  'partner1': PersonaInfo('لوحة الشريكين', 'Partners board', 'الإيرادات والتسويات والقرارات المشتركة', 'Revenue, settlements and joint decisions', Icons.account_balance_rounded, EnkColors.gold),
};

/// The trial home page: no sign-in — pick a role and start.
class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key});
  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  String? entering;

  Future<void> _enter(Persona p) async {
    setState(() => entering = p.id);
    final s = context.read<Session>();
    try {
      await s.enterDemo(p);
    } catch (e) {
      if (mounted) toast(context, errorText(context, e), error: true);
    } finally {
      if (mounted) setState(() => entering = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final t = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final cols = width > 1000 ? 4 : (width > 640 ? 3 : 2);
    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0xFF0B7A72), Color(0xFF14558F), EnkColors.lapis], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 36),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1000),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(padding: const EdgeInsets.all(7), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: const EnkiduMark(size: 30)),
                        const SizedBox(width: 10),
                        const Text('Enkidu IQ', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                        const Spacer(),
                        TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          onPressed: s.toggleLocale,
                          icon: const Icon(Icons.translate, size: 18),
                          label: Text(s.locale.languageCode == 'ar' ? 'English' : 'العربية'),
                        ),
                      ]),
                      const SizedBox(height: 36),
                      Text(tr(context, 'رعايتك الصحية\nفي مكان واحد', 'Your healthcare,\nin one place'), style: t.displaySmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700, height: 1.25)),
                      const SizedBox(height: 14),
                      Text(
                        tr(context, 'منصة عراقية تربط المريض بطبيبه وصيدليته ومختبره: موعد، وتقرير، ووصفة إلكترونية، ورسائل آمنة.', 'An Iraqi platform connecting patients with their doctor, pharmacy and lab: bookings, notes, e-prescriptions and secure messages.'),
                        style: t.titleMedium?.copyWith(color: Colors.white.withValues(alpha: 0.88), height: 1.6),
                      ),
                      const SizedBox(height: 22),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final f in [
                          (Icons.badge_outlined, tr(context, 'بطاقة صحية رقمية', 'Digital health card')),
                          (Icons.calendar_month_outlined, tr(context, 'حجز فوري', 'Instant booking')),
                          (Icons.receipt_long_outlined, tr(context, 'وصفة إلكترونية', 'E-prescription')),
                          (Icons.lock_outline, tr(context, 'خصوصية تامة', 'Privacy first')),
                        ])
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(30), border: Border.all(color: Colors.white24)),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(f.$1, color: Colors.white, size: 16), const SizedBox(width: 6), Text(f.$2, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500))]),
                          ),
                      ]),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 26, 20, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // Blood bank: open to everyone, the widest door into the app.
                  InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: entering != null ? null : () => _enter(demoPersonas.firstWhere((p) => p.id == 'donor')),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        gradient: const LinearGradient(colors: [Color(0xFFFDE4EE), Color(0xFFF8C6D8)], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
                      ),
                      child: Row(children: [
                        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(16)), child: const Icon(Icons.bloodtype_rounded, color: Color(0xFFC9567F), size: 34)),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(tr(context, 'بنك الدم — نداءات استغاثة حيّة', 'Blood bank — live emergency calls'), style: const TextStyle(color: Color(0xFF8A2D52), fontSize: 18, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text(tr(context, 'المستشفيات تطلب، والمتبرع المتوافق القريب يصله النداء فورًا. تبرعك قد ينقذ ثلاث أرواح.', 'Hospitals call, nearby compatible donors are alerted at once.'), style: const TextStyle(color: Color(0xFF9C4A6B), fontSize: 13)),
                          ]),
                        ),
                        if (entering == 'donor') const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFC9567F))) else const Icon(Icons.chevron_right, color: Color(0xFF8A2D52)),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Clinics directory: public, no sign-in needed to browse.
                  InkWell(
                    borderRadius: BorderRadius.circular(22),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ClinicDirectoryScreen())),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        gradient: const LinearGradient(colors: [Color(0xFF00838F), Color(0xFFAD1457)], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
                      ),
                      child: Row(children: [
                        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(16)), child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 32)),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(tr(context, 'دليل العيادات والمراكز', 'Clinics directory'), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text(tr(context, 'تمريضية للرجال والنساء، تجميل، ليزر، زراعة شعر، عناية بالبشرة — مع الموقع والخدمات والدردشة.', 'Nursing (men/women), cosmetic, laser, hair, skin — with map, services and chat.'), style: const TextStyle(color: Colors.white70, fontSize: 13)),
                          ]),
                        ),
                        const Icon(Icons.chevron_right, color: Colors.white),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(tr(context, 'جرّب التطبيق الآن', 'Try it now'), style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(tr(context, 'اختر الدور الذي تريد تجربته، وتستطيع التبديل بين الأدوار في أي وقت.', 'Pick a role to explore. You can switch roles at any time.'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                ]),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: width > 1040 ? (width - 1000) / 2 : 20, vertical: 8),
          sliver: SliverGrid.count(
            crossAxisCount: cols,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: cols == 2 ? 0.92 : 1.15,
            children: [
              for (final p in demoPersonas) _PersonaCard(info: personaInfo[p.id]!, busy: entering == p.id, disabled: entering != null, onTap: () => _enter(p)),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 36),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.info_outline, size: 18, color: EnkColors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      tr(context, 'نسخة تجريبية مفتوحة للعرض. جميع الأسماء والبيانات وهمية، فلا تُدخل معلومات طبية حقيقية.', 'Open demo version. All names and data are fictional — do not enter real medical information.'),
                      style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _PersonaCard extends StatelessWidget {
  const _PersonaCard({required this.info, required this.onTap, required this.busy, required this.disabled});
  final PersonaInfo info;
  final VoidCallback onTap;
  final bool busy;
  final bool disabled;
  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: disabled ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: info.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
              child: busy ? Padding(padding: const EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2.5, color: info.color)) : personaGlyph(info, 28),
            ),
            const Spacer(),
            Text(tr(context, info.ar, info.en), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(tr(context, info.descAr, info.descEn), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.45, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Row(children: [
              Text(tr(context, 'ابدأ', 'Start'), style: TextStyle(color: info.color, fontWeight: FontWeight.w700)),
              const SizedBox(width: 4),
              Icon(Icons.arrow_forward_rounded, size: 18, color: info.color),
            ]),
          ]),
        ),
      ),
    );
  }
}
