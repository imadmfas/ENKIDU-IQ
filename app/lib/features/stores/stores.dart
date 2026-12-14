import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../clinic/follow_ups.dart';

const storeTypes = {'MEDICAL_SUPPLY', 'BABY_STORE'};
bool isStore(Map o) => storeTypes.contains(o['type']);

String orderStatusAr(BuildContext c, String s) => switch (s) {
      'PENDING' => tr(c, 'بانتظار التأكيد', 'Pending'),
      'CONFIRMED' => tr(c, 'مؤكَّد', 'Confirmed'),
      'READY' => tr(c, 'جاهز للاستلام', 'Ready'),
      'OUT_FOR_DELIVERY' => tr(c, 'في الطريق', 'Out for delivery'),
      'DELIVERED' => tr(c, 'تم التسليم', 'Delivered'),
      'CANCELLED' => tr(c, 'ملغى', 'Cancelled'),
      _ => s,
    };

Color orderStatusColor(String s) => switch (s) {
      'PENDING' => EnkColors.warning,
      'DELIVERED' => EnkColors.success,
      'CANCELLED' => EnkColors.danger,
      _ => EnkColors.lapis,
    };

/// Products of a store with a cart; used inside the store's public page.
class StoreCatalogue extends StatefulWidget {
  const StoreCatalogue({super.key, required this.store, required this.color});
  final Map store;
  final Color color;
  @override
  State<StoreCatalogue> createState() => _StoreCatalogueState();
}

class _StoreCatalogueState extends State<StoreCatalogue> {
  final cart = <String, int>{};
  List<Map<String, dynamic>> products = [];
  String q = '';
  String? cat;

  int get total => products.where((p) => cart.containsKey(p['id'])).fold(0, (t, p) => t + (p['priceIqd'] as int) * cart[p['id']]!);
  int get count => cart.values.fold(0, (a, b) => a + b);

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Section(
      title: widget.store['type'] == 'BABY_STORE' ? tr(context, 'الحليب والمنتجات', 'Formula & products') : tr(context, 'المستلزمات والأسعار', 'Supplies & prices'),
      child: Loader<List>(
        load: () async => await api.get('/public/stores/${widget.store['id']}/products') as List,
        builder: (context, list, reload) {
          products = list.cast<Map<String, dynamic>>();
          final cats = {for (final p in products) if (p['category'] != null) p['category'] as String}.toList();
          final shown = products.where((p) => (cat == null || p['category'] == cat) && (q.isEmpty || '${p['name']} ${p['brand'] ?? ''}'.contains(q))).toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search), hintText: tr(context, 'ابحث عن منتج', 'Search products')), onChanged: (v) => setState(() => q = v.trim())),
            const SizedBox(height: 8),
            if (cats.length > 1)
              Wrap(spacing: 6, runSpacing: 6, children: [
                ChoiceChip(label: Text(tr(context, 'الكل', 'All')), selected: cat == null, onSelected: (_) => setState(() => cat = null)),
                for (final c in cats) ChoiceChip(label: Text(c), selected: cat == c, onSelected: (_) => setState(() => cat = c)),
              ]),
            for (final p in shown) _productRow(p),
            if (count > 0) ...[
              const SizedBox(height: 10),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: widget.color, minimumSize: const Size.fromHeight(52)),
                icon: Badge(label: Text('$count'), child: const Icon(Icons.shopping_cart_checkout_rounded)),
                label: Text(tr(context, 'إتمام الطلب — ${fmtIqd(total)}', 'Checkout — ${fmtIqd(total)}')),
                onPressed: _checkout,
              ),
            ],
          ]);
        },
      ),
    );
  }

  Widget _productRow(Map<String, dynamic> p) {
    final n = cart[p['id']] ?? 0;
    final inStock = p['inStock'] == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: widget.color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
          child: Icon(widget.store['type'] == 'BABY_STORE' ? Icons.child_care_rounded : Icons.medical_services_outlined, color: widget.color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              [if (p['brand'] != null) '${p['brand']}', if (p['ageRange'] != null) '${p['ageRange']}', if (p['unit'] != null) '${p['unit']}', if (!inStock) tr(context, 'غير متوفر حاليًّا', 'Out of stock')].join(' · '),
              style: TextStyle(fontSize: 12, color: inStock ? Theme.of(context).colorScheme.onSurfaceVariant : EnkColors.danger),
            ),
            Text(fmtIqd(p['priceIqd']), style: TextStyle(fontWeight: FontWeight.w700, color: widget.color)),
          ]),
        ),
        if (!inStock)
          const SizedBox.shrink()
        else if (n == 0)
          OutlinedButton(onPressed: () => setState(() => cart[p['id'] as String] = 1), child: Text(tr(context, 'أضف', 'Add')))
        else
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: () => setState(() => n == 1 ? cart.remove(p['id']) : cart[p['id'] as String] = n - 1)),
            Text('$n', style: const TextStyle(fontWeight: FontWeight.w800)),
            IconButton(icon: Icon(Icons.add_circle, color: widget.color), onPressed: () => setState(() => cart[p['id'] as String] = n + 1)),
          ]),
      ]),
    );
  }

  Future<void> _checkout() async {
    final s = context.read<Session>();
    if (!s.signedIn) return toast(context, tr(context, 'ادخل إلى التطبيق أولًا لإرسال الطلب', 'Sign in to order'), error: true);
    final phone = TextEditingController(text: '${s.me?['phone'] ?? ''}');
    final address = TextEditingController();
    final note = TextEditingController();
    String fulfilment = 'DELIVERY';
    final myClinics = s.orgsWithRoles(['ORG_OWNER', 'DOCTOR', 'DENTIST', 'NURSE', 'RECEPTIONIST']).where((o) => o['type'] == 'CLINIC' || o['type'] == 'HOSPITAL').toList();
    String? forOrg;
    final key = Api.newKey();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(c).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr(c, 'تأكيد الطلب', 'Confirm order'), style: Theme.of(c).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final p in products.where((p) => cart.containsKey(p['id'])))
                Row(children: [Expanded(child: Text('${p['name']} × ${cart[p['id']]}')), Text(fmtIqd((p['priceIqd'] as int) * cart[p['id']]!))]),
              const Divider(),
              Row(children: [Expanded(child: Text(tr(c, 'المجموع', 'Total'), style: const TextStyle(fontWeight: FontWeight.w800))), Text(fmtIqd(total), style: TextStyle(fontWeight: FontWeight.w800, color: widget.color))]),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'DELIVERY', icon: const Icon(Icons.delivery_dining_rounded), label: Text(tr(c, 'توصيل', 'Delivery'))),
                  ButtonSegment(value: 'PICKUP', icon: const Icon(Icons.storefront_rounded), label: Text(tr(c, 'استلام من المحل', 'Pickup'))),
                ],
                selected: {fulfilment},
                onSelectionChanged: (v) => set(() => fulfilment = v.first),
              ),
              if (fulfilment == 'DELIVERY') TextField(controller: address, decoration: InputDecoration(labelText: tr(c, 'عنوان التوصيل وأقرب نقطة دالة', 'Address & landmark'))),
              TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(c, 'رقم الهاتف', 'Phone'))),
              TextField(controller: note, decoration: InputDecoration(labelText: tr(c, 'ملاحظة (اختياري)', 'Note (optional)'))),
              if (myClinics.isNotEmpty)
                DropdownButtonFormField<String?>(
                  initialValue: forOrg,
                  decoration: InputDecoration(labelText: tr(c, 'الطلب باسم', 'Order for')),
                  items: [DropdownMenuItem(value: null, child: Text(tr(c, 'شخصي', 'Myself'))), for (final o in myClinics) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']}'))],
                  onChanged: (v) => set(() => forOrg = v),
                ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: widget.color.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(Icons.payments_outlined, color: widget.color),
                  const SizedBox(width: 8),
                  Expanded(child: Text(tr(c, 'الدفع نقدًا عند الاستلام. الدفع ببطاقة الرافدين يُفعَّل لاحقًا.', 'Cash on delivery for now; card payment comes later.'), style: const TextStyle(fontSize: 12.5))),
                ]),
              ),
              const SizedBox(height: 12),
              FilledButton(style: FilledButton.styleFrom(backgroundColor: widget.color, minimumSize: const Size.fromHeight(50)), onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'إرسال الطلب', 'Place order'))),
            ]),
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final r = await guard(
      context,
      () => s.api.post('/stores/${widget.store['id']}/orders', {
        'items': [for (final e in cart.entries) {'productId': e.key, 'qty': e.value}],
        'fulfilment': fulfilment,
        if (address.text.trim().isNotEmpty) 'address': address.text.trim(),
        'phone': phone.text.trim(),
        if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
        'buyerOrgId': ?forOrg,
        'idempotencyKey': key,
      }),
    );
    if (r == null || !mounted) return;
    setState(cart.clear);
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: Icon(Icons.check_circle_rounded, color: widget.color, size: 40),
        title: Text(tr(c, 'وصل طلبك إلى المحل', 'Order sent')),
        content: Text(tr(c, 'رقم الطلب ${(r as Map)['orderNumber']}. ستصلك إشعارات بكل تغيير في حالته، وتجده في «طلباتي من المتاجر».', 'Order ${r['orderNumber']}. You will be notified of every update.')),
        actions: [FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr(c, 'حسنًا', 'OK')))],
      ),
    );
  }
}

/// The buyer's orders from supply offices and formula shops.
class MyStoreOrdersScreen extends StatelessWidget {
  const MyStoreOrdersScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'طلباتي من المتاجر', 'My store orders'))),
      body: Loader<List>(
        load: () async => await api.get('/me/store-orders') as List,
        empty: EmptyState(icon: Icons.shopping_bag_outlined, title: tr(context, 'لا طلبات بعد', 'No orders yet'), body: tr(context, 'اطلب المستلزمات الطبية أو حليب الأطفال من دليل العيادات والمتاجر.', 'Order supplies or formula from the directory.')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final o in list.cast<Map<String, dynamic>>())
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: Text('${(o['store'] as Map?)?['nameAr'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
                    _Pill(orderStatusAr(context, o['status'] as String), orderStatusColor(o['status'] as String)),
                  ]),
                  Text('${o['orderNumber']} · ${fmtDateTime(context, o['createdAt'])}', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 6),
                  for (final it in (o['items'] as List).cast<Map>()) Text('• ${it['name']} × ${it['qty']}'),
                  const SizedBox(height: 4),
                  Row(children: [
                    Text(fmtIqd(o['totalIqd']), style: const TextStyle(fontWeight: FontWeight.w800)),
                    const Spacer(),
                    if ((o['store'] as Map?)?['whatsapp'] != null)
                      IconButton(icon: const Icon(Icons.chat_rounded, color: Color(0xFF128C4A)), onPressed: () => openExternal(context, 'https://wa.me/${'${(o['store'] as Map)['whatsapp']}'.replaceAll(RegExp(r'\D'), '')}?text=${Uri.encodeComponent('بخصوص طلبي رقم ${o['orderNumber']}')}')),
                    if (o['status'] == 'PENDING')
                      TextButton(
                        onPressed: () async {
                          await guard(context, () => api.patch('/stores/orders/${o['id']}', {'status': 'CANCELLED'}), success: tr(context, 'أُلغي الطلب', 'Cancelled'));
                          await reload();
                        },
                        child: Text(tr(context, 'إلغاء', 'Cancel'), style: const TextStyle(color: EnkColors.danger)),
                      ),
                  ]),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Shop owner / staff: incoming orders and the product list.
class StoreManageScreen extends StatelessWidget {
  const StoreManageScreen({super.key, required this.org});
  final Map org;
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${org['nameAr']}'),
          bottom: TabBar(tabs: [Tab(text: tr(context, 'الطلبات', 'Orders')), Tab(text: tr(context, 'المنتجات والأسعار', 'Products'))]),
        ),
        body: TabBarView(children: [_StoreOrders(orgId: org['id'] as String), _StoreProducts(orgId: org['id'] as String)]),
      ),
    );
  }
}

class _StoreOrders extends StatefulWidget {
  const _StoreOrders({required this.orgId});
  final String orgId;
  @override
  State<_StoreOrders> createState() => _StoreOrdersState();
}

class _StoreOrdersState extends State<_StoreOrders> {
  String filter = 'open';
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Loader<List>(
      key: k,
      load: () async => await api.get('/stores/${widget.orgId}/orders', query: {if (filter == 'done') 'status': 'done'}) as List,
      builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
        SegmentedButton<String>(
          segments: [ButtonSegment(value: 'open', label: Text(tr(context, 'قيد التنفيذ', 'Open'))), ButtonSegment(value: 'done', label: Text(tr(context, 'المنتهية', 'Closed')))],
          selected: {filter},
          onSelectionChanged: (v) => setState(() {
            filter = v.first;
            k = UniqueKey();
          }),
        ),
        if (list.isEmpty) EmptyState(icon: Icons.inbox_rounded, title: tr(context, 'لا طلبات', 'No orders')),
        for (final o in list.cast<Map<String, dynamic>>())
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text('${o['buyerOrgName'] ?? o['buyerName'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700))),
                  _Pill(orderStatusAr(context, o['status'] as String), orderStatusColor(o['status'] as String)),
                ]),
                Text('${o['orderNumber']} · ${fmtDateTime(context, o['createdAt'])} · ${o['fulfilment'] == 'DELIVERY' ? tr(context, 'توصيل', 'Delivery') : tr(context, 'استلام', 'Pickup')}', style: Theme.of(context).textTheme.bodySmall),
                if (o['address'] != null) Text('📍 ${o['address']}'),
                if (o['note'] != null) Text('📝 ${o['note']}'),
                const SizedBox(height: 6),
                for (final it in (o['items'] as List).cast<Map>()) Text('• ${it['name']} × ${it['qty']} — ${fmtIqd((it['priceIqd'] as int) * (it['qty'] as int))}'),
                Text(tr(context, 'المجموع ${fmtIqd(o['totalIqd'])} — نقدًا', 'Total ${fmtIqd(o['totalIqd'])} — cash'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  IconButton.filledTonal(icon: const Icon(Icons.call_rounded), onPressed: () => openExternal(context, 'tel:${o['phone']}')),
                  IconButton.filledTonal(icon: const Icon(Icons.chat_rounded), onPressed: () => openExternal(context, 'https://wa.me/${'${o['phone']}'.replaceAll(RegExp(r'\D'), '')}?text=${Uri.encodeComponent('بخصوص طلبك رقم ${o['orderNumber']}')}')),
                  for (final next in _next(o['status'] as String, o['fulfilment'] as String))
                    (next == 'CANCELLED' ? OutlinedButton.new : FilledButton.new)(
                      onPressed: () async {
                        await guard(context, () => api.patch('/stores/orders/${o['id']}', {'status': next}));
                        await reload();
                      },
                      child: Text(_action(context, next)),
                    ),
                ]),
              ]),
            ),
          ),
      ]),
    );
  }

  List<String> _next(String s, String f) => switch (s) {
        'PENDING' => ['CONFIRMED', 'CANCELLED'],
        'CONFIRMED' => [f == 'DELIVERY' ? 'OUT_FOR_DELIVERY' : 'READY', 'CANCELLED'],
        'READY' => ['DELIVERED'],
        'OUT_FOR_DELIVERY' => ['DELIVERED'],
        _ => [],
      };

  String _action(BuildContext c, String s) => switch (s) {
        'CONFIRMED' => tr(c, 'تأكيد', 'Confirm'),
        'READY' => tr(c, 'جاهز للاستلام', 'Ready'),
        'OUT_FOR_DELIVERY' => tr(c, 'خرج للتوصيل', 'Out for delivery'),
        'DELIVERED' => tr(c, 'تم التسليم', 'Delivered'),
        'CANCELLED' => tr(c, 'رفض/إلغاء', 'Cancel'),
        _ => s,
      };
}

class _StoreProducts extends StatefulWidget {
  const _StoreProducts({required this.orgId});
  final String orgId;
  @override
  State<_StoreProducts> createState() => _StoreProductsState();
}

class _StoreProductsState extends State<_StoreProducts> {
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(icon: const Icon(Icons.add), label: Text(tr(context, 'منتج جديد', 'New product')), onPressed: () => _edit(context)),
      body: Loader<List>(
        key: k,
        load: () async => await api.get('/stores/${widget.orgId}/products') as List,
        empty: EmptyState(icon: Icons.inventory_2_outlined, title: tr(context, 'أضف منتجاتك وأسعارها', 'Add your products')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final p in list.cast<Map<String, dynamic>>())
            Card(
              child: ListTile(
                title: Text('${p['name']}', style: TextStyle(decoration: p['active'] == true ? null : TextDecoration.lineThrough)),
                subtitle: Text([fmtIqd(p['priceIqd']), if (p['category'] != null) '${p['category']}', if (p['ageRange'] != null) '${p['ageRange']}'].join(' · ')),
                onTap: () => _price(context, p),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(p['inStock'] == true ? tr(context, 'متوفر', 'In stock') : tr(context, 'نفد', 'Out'), style: TextStyle(fontSize: 12, color: p['inStock'] == true ? EnkColors.success : EnkColors.danger)),
                  Switch(
                    value: p['inStock'] == true,
                    onChanged: (v) async {
                      await guard(context, () => api.patch('/stores/products/${p['id']}', {'inStock': v}));
                      await reload();
                    },
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 70),
        ]),
      ),
    );
  }

  Future<void> _price(BuildContext context, Map<String, dynamic> p) async {
    final price = TextEditingController(text: '${p['priceIqd']}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${p['name']}'),
        content: TextField(controller: price, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(c, 'السعر (د.ع)', 'Price (IQD)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(c, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'حفظ', 'Save'))),
        ],
      ),
    );
    if (ok != true || !context.mounted || int.tryParse(price.text.trim()) == null) return;
    await guard(context, () => context.read<Session>().api.patch('/stores/products/${p['id']}', {'priceIqd': int.parse(price.text.trim())}));
    setState(() => k = UniqueKey());
  }

  Future<void> _edit(BuildContext context) async {
    final name = TextEditingController(), brand = TextEditingController(), category = TextEditingController(), unit = TextEditingController(), price = TextEditingController(), age = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr(c, 'منتج جديد', 'New product')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: InputDecoration(labelText: tr(c, 'الاسم', 'Name'))),
            TextField(controller: brand, decoration: InputDecoration(labelText: tr(c, 'الماركة (اختياري)', 'Brand'))),
            TextField(controller: category, decoration: InputDecoration(labelText: tr(c, 'الصنف (مثل: مرحلة 1، أجهزة قياس)', 'Category'))),
            TextField(controller: unit, decoration: InputDecoration(labelText: tr(c, 'الوحدة (علبة، قطعة…)', 'Unit'))),
            TextField(controller: age, decoration: InputDecoration(labelText: tr(c, 'العمر المناسب (لحليب الأطفال)', 'Age range'))),
            TextField(controller: price, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(c, 'السعر (د.ع)', 'Price (IQD)'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(c, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'إضافة', 'Add'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    String? opt(TextEditingController t) => t.text.trim().isEmpty ? null : t.text.trim();
    await guard(
      context,
      () => context.read<Session>().api.post('/stores/${widget.orgId}/products', {
        'name': name.text.trim(),
        'brand': ?opt(brand),
        'category': ?opt(category),
        'unit': ?opt(unit),
        'ageRange': ?opt(age),
        'priceIqd': int.tryParse(price.text.trim()) ?? 0,
      }),
      success: tr(context, 'أُضيف المنتج', 'Added'),
    );
    setState(() => k = UniqueKey());
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );
}
