
part of '../app.dart';

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key, required this.store, required this.open});
  final LocalStore store;
  final ValueChanged<String> open;
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}
class _OrdersPageState extends State<OrdersPage> {
  final _search = TextEditingController();
  String _status = '';
  late Future<List<Map<String, Object?>>> _future;
  @override
  void initState() {
    super.initState();
    _refresh();
    widget.store.dataRevision.addListener(_onStoreDataChanged);
  }
  void _onStoreDataChanged() {
    if (mounted) setState(_refresh);
  }
  void _refresh() => _future = widget.store.orders(query: _search.text, status: _status);
  bool _can(String permission) => AuthService.can(widget.store.authenticatedUser?.role ?? '', permission);
  @override
  void dispose() {
    widget.store.dataRevision.removeListener(_onStoreDataChanged);
    _search.dispose();
    super.dispose();
  }
  void _newOrder() => widget.open('nueva_orden');

  Future<void> _scanOrderLabel() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage(qrOnly: true)),
    );
    if (code == null || !mounted) return;
    final match = RegExp(r'^ESHOKFIX:ORDER:(\d+)$').firstMatch(code.trim());
    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('El código no corresponde a una etiqueta de orden eShokFix.'),
      ));
      return;
    }
    final orderId = int.tryParse(match.group(1)!);
    if (orderId == null) return;
    final order = await widget.store.order(orderId);
    if (!mounted) return;
    if (order == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No se encontró la orden asociada a esta etiqueta.'),
      ));
      return;
    }
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => OrderDetailPage(store: widget.store, orderId: orderId),
    ));
    if (mounted) setState(_refresh);
  }

  @override
  Widget build(BuildContext context) => PageFrame(child: Stack(children: [
    Column(children: [
      Row(children: [
        Expanded(child: TextField(
          key: _interfaceTourKey('orders_search'),
          controller: _search,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar folio, cliente, teléfono o modelo',
          ),
          onChanged: (_) => setState(_refresh),
        )),
        if (_can('orders.manage')) ...[
          const SizedBox(width: 8),
          FilledButton.icon(
            key: _interfaceTourKey('orders_new'),
            onPressed: _newOrder,
            icon: const Icon(Icons.add, size: 17),
            label: const Text('Nueva'),
          ),
        ],
      ]),
    const SizedBox(height: 12),
    Row(children: [
      const Expanded(child: Text('Filtrar órdenes', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
      Text(_status.isEmpty ? 'Todos los estados' : OrderWorkflow.label(_status),
        style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
    ]),
    const SizedBox(height: 6),
    SizedBox(key: _interfaceTourKey('orders_filters'), height: 38, child: ListView(scrollDirection: Axis.horizontal, children: [
      _filterChip('Todas', ''), ...OrderWorkflow.statuses.map((s) => _filterChip(OrderWorkflow.label(s), s)),
    ])),
    const SizedBox(height: 7),
    Expanded(child: KeyedSubtree(key: _interfaceTourKey('orders_list'), child: FutureBuilder<List<Map<String, Object?>>>(future: _future, builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final rows = snap.data!;
      if (rows.isEmpty) return const EmptyState(title: 'No hay órdenes', message: 'Prueba otra búsqueda o registra una nueva orden.');
      return RefreshIndicator(onRefresh: () async => setState(_refresh), child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: rows.length,
        itemBuilder: (_, i) {
          final row = rows[i];
          return OrderListTile(order: row, onTap: () async {
            await Navigator.push(context, MaterialPageRoute(
              builder: (_) => OrderDetailPage(store: widget.store, orderId: row['id'] as int),
            ));
            if (!mounted) return;
            final freshOrders = await widget.store.orders(query: _search.text, status: _status);
            if (!mounted) return;
            setState(() => _future = Future.value(freshOrders));
          });
        },
      ));
    }))),
    ]),
    Positioned(
      right: 12,
      bottom: 12,
      child: FloatingActionButton(
        key: _interfaceTourKey('orders_qr'),
        heroTag: 'orders_qr_scanner',
        tooltip: 'Escanear etiqueta QR',
        onPressed: _scanOrderLabel,
        backgroundColor: eShokPurple,
        foregroundColor: Colors.white,
        child: const Icon(Icons.qr_code_scanner, size: 27),
      ),
    ),
  ]));
  Widget _filterChip(String label, String value) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      label: Text(label),
      selected: _status == value,
      onSelected: (_) => setState(() { _status = value; _refresh(); }),
      labelStyle: TextStyle(fontSize: 10, fontWeight: FontWeight.w700,
        color: _status == value ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant),
      selectedColor: Theme.of(context).colorScheme.secondary.withValues(alpha: .35),
      backgroundColor: Theme.of(context).colorScheme.surface,
      side: BorderSide(color: Theme.of(context).dividerColor),
    ),
  );
}

class PatternLockPad extends StatefulWidget {
  const PatternLockPad({super.key, required this.onChanged});
  final ValueChanged<List<int>> onChanged;
  @override
  State<PatternLockPad> createState() => _PatternLockPadState();
}
class _PatternLockPadState extends State<PatternLockPad> {
  final List<int> _nodes = [];
  int? _hit(Offset p, Size s) {
    final w=s.width/3, h=s.height/3, c=(p.dx/w).floor().clamp(0,2), r=(p.dy/h).floor().clamp(0,2);
    return (Offset((c+.5)*w,(r+.5)*h)-p).distance < w*.48 ? r*3+c : null;
  }
  void _add(Offset p, Size s) { final n=_hit(p,s); if(n!=null&&!_nodes.contains(n)){setState(()=>_nodes.add(n));widget.onChanged(List.unmodifiable(_nodes));} }
  @override
  Widget build(BuildContext context)=>Column(children:[
    const Text('Dibuja el patrón deslizando sobre los puntos',style:TextStyle(fontSize:10,color:Color(0xFF81768D))),
    const SizedBox(height:8),
    SizedBox(width:270,height:270,child:LayoutBuilder(builder:(context,c){
      final size=Size(c.maxWidth,c.maxHeight);
      return GestureDetector(onPanStart:(d){_nodes.clear();_add(d.localPosition,size);},onPanUpdate:(d)=>_add(d.localPosition,size),onPanEnd:(_)=>widget.onChanged(List.unmodifiable(_nodes)),child:CustomPaint(size:size,painter:_PatternLockPainter(List.unmodifiable(_nodes), Directionality.of(context))));
    })),
    Text(_nodes.length<4?'Selecciona al menos 4 puntos.':'${_nodes.length} puntos seleccionados',style:const TextStyle(fontSize:10,color:eShokPurple,fontWeight:FontWeight.w700)),
  ]);
}
class _PatternLockPainter extends CustomPainter {
  _PatternLockPainter(this.nodes, this.textDirection);
  final List<int> nodes;
  final ui.TextDirection textDirection;
  @override void paint(Canvas canvas,Size size){
    final w=size.width/3,h=size.height/3;
    Offset at(int n)=>Offset((n%3+.5)*w,(n~/3+.5)*h);
    final line=Paint()..color=eShokPurpleLight..strokeWidth=5..strokeCap=StrokeCap.round;
    for(var i=1;i<nodes.length;i++){final a=at(nodes[i-1]),b=at(nodes[i]);canvas.drawLine(a,b,line);final d=b-a,u=d/d.distance,n=Offset(-u.dy,u.dx),tip=b-u*16;final p=Path()..moveTo(tip.dx,tip.dy)..lineTo(tip.dx-u.dx*9+n.dx*5,tip.dy-u.dy*9+n.dy*5)..lineTo(tip.dx-u.dx*9-n.dx*5,tip.dy-u.dy*9-n.dy*5)..close();canvas.drawPath(p,Paint()..color=eShokPurple);}
    for(var i=0;i<9;i++){
      final c=at(i),selected=nodes.contains(i);
      canvas.drawCircle(c,14,Paint()..color=selected?eShokPurpleLight:const Color(0xFFE2DCEB));
      canvas.drawCircle(c,6,Paint()..color=eShokInk);
      if(nodes.isNotEmpty&&nodes.first==i){
        final marker=Paint()..color=eShokPurpleLight..style=PaintingStyle.stroke..strokeWidth=2.5;
        canvas.drawCircle(c,19,marker);
        final label=TextPainter(text:const TextSpan(text:'INICIO',style:TextStyle(fontSize:8,fontWeight:FontWeight.w900,color:eShokPurple)),textDirection:textDirection)..layout();
        label.paint(canvas,Offset(c.dx-label.width/2,c.dy-34));
      }
      if(nodes.length>1&&nodes.last==i){
        final marker=Paint()..color=eShokPurple..style=PaintingStyle.stroke..strokeWidth=2.5;
        canvas.drawCircle(c,20,marker);
        final label=TextPainter(text:const TextSpan(text:'FINAL',style:TextStyle(fontSize:8,fontWeight:FontWeight.w900,color:eShokPurple)),textDirection:textDirection)..layout();
        label.paint(canvas,Offset(c.dx-label.width/2,c.dy-35));
      }
    }
  }
  @override bool shouldRepaint(covariant _PatternLockPainter old)=>old.nodes!=nodes || old.textDirection!=textDirection;
}

class NewOrderPage extends StatefulWidget {
  const NewOrderPage({super.key, required this.store, required this.onBack, required this.onCreated});
  final LocalStore store;
  final VoidCallback onBack;
  final VoidCallback onCreated;
  @override
  State<NewOrderPage> createState() => _NewOrderPageState();
}

class _NewOrderPageState extends State<NewOrderPage> {
  bool _can(String permission) => AuthService.can(widget.store.authenticatedUser?.role ?? '', permission);
  final _form = GlobalKey<FormState>();
  final _brand = TextEditingController();
  String _equipmentType = 'Teléfono';
  String _brandChoice = '';
  String _consolePart = 'Consola';
  String _modelChoice = '';
  static const Map<String, List<String>> _consoleModels = {
    'Microsoft': ['Xbox 360','Xbox One','Xbox One S','Xbox One X','Xbox Series S','Xbox Series X'],
    'Sony': ['PlayStation 3','PlayStation 4','PlayStation 4 Slim','PlayStation 4 Pro','PlayStation 5','PlayStation 5 Slim','PSP','PS Vita'],
    'Nintendo': ['Nintendo Switch','Nintendo Switch Lite','Nintendo Switch OLED','Nintendo DS','Nintendo DS Lite','Nintendo DSi','Nintendo 2DS','Nintendo 3DS','New Nintendo 3DS','New Nintendo 3DS XL'],
    'Valve': ['Steam Deck','Steam Deck OLED'],
  };
  List<String> get _consoleModelOptions {
    final brand = _brand.text.trim();
    if (brand == 'Microsoft' && _consolePart == 'Mando') return ['Xbox 360 Controller','Xbox One Controller','Xbox Series Controller'];
    if (brand == 'Sony' && _consolePart == 'Mando') return ['DualShock 3','DualShock 4','DualSense','DualSense Edge'];
    final models = brand == 'Microsoft' || brand == 'Sony' || brand == 'Nintendo' || brand == 'Valve' ? (_consolePart == 'Mando' ? (brand == 'Microsoft' ? ['Xbox 360 Controller','Xbox One Controller','Xbox Series Controller'] : ['DualShock 3','DualShock 4','DualSense','DualSense Edge']) : (_consoleModels[brand] ?? const <String>[])) : const <String>[];
    return ['Otro modelo', ...models.where((model) => model != 'Otro modelo')];
  }
  bool get _supportsControllerSelection => _equipmentType == 'Consola' && (_brand.text == 'Microsoft' || _brand.text == 'Sony');
  final Map<String, List<String>> _appleModels = {
    'Teléfono': [
      'iPhone 17 Pro Max','iPhone 17 Pro','iPhone 17','iPhone Air',
      'iPhone 16 Pro Max','iPhone 16 Pro','iPhone 16 Plus','iPhone 16',
      'iPhone 16e','iPhone 15 Pro Max','iPhone 15 Pro','iPhone 15 Plus','iPhone 15',
      'iPhone 14 Pro Max','iPhone 14 Pro','iPhone 14 Plus','iPhone 14',
      'iPhone 13 Pro Max','iPhone 13 Pro','iPhone 13','iPhone 13 mini',
      'iPhone 12 Pro Max','iPhone 12 Pro','iPhone 12','iPhone 12 mini',
      'iPhone 11 Pro Max','iPhone 11 Pro','iPhone 11',
      'iPhone XS Max','iPhone XS','iPhone XR','iPhone X',
      'iPhone 8 Plus','iPhone 8','iPhone 7 Plus','iPhone 7',
      'iPhone 6s Plus','iPhone 6s','iPhone SE (3.ª generación)',
      'iPhone SE (2.ª generación)','iPhone SE (1.ª generación)',
    ],
    'Tablet': [
      'iPad Pro 13 pulgadas (M4)','iPad Pro 11 pulgadas (M4)',
      'iPad Pro 12.9 pulgadas (6.ª generación)','iPad Pro 11 pulgadas (4.ª generación)',
      'iPad Pro 12.9 pulgadas (5.ª generación)','iPad Pro 11 pulgadas (3.ª generación)',
      'iPad Air 13 pulgadas (M3)','iPad Air 11 pulgadas (M3)',
      'iPad Air (5.ª generación)','iPad Air (4.ª generación)',
      'iPad (A16)','iPad (10.ª generación)','iPad (9.ª generación)',
      'iPad mini (A17 Pro)','iPad mini (6.ª generación)','iPad mini (5.ª generación)',
    ],
    'Computadora': [
      'MacBook Air 13 pulgadas (M4)','MacBook Air 15 pulgadas (M4)',
      'MacBook Air 13 pulgadas (M3)','MacBook Air 15 pulgadas (M3)',
      'MacBook Pro 14 pulgadas (M4)','MacBook Pro 16 pulgadas (M4 Pro/Max)',
      'MacBook Pro 14 pulgadas (M3)','MacBook Pro 16 pulgadas (M3 Pro/Max)',
      'iMac 24 pulgadas (M4)','iMac 24 pulgadas (M3)',
      'Mac mini (M4)','Mac mini (M4 Pro)',
      'Mac Studio (M4 Max)','Mac Studio (M3 Ultra)',
      'Mac Pro (M2 Ultra)',
    ],
  };
  List<String> get _appleModelOptions => [
    'Otro modelo',
    ...(_appleModels[_equipmentType] ?? const <String>[]).where((model) => model != 'Otro modelo'),
  ];
  bool get _usesDeviceCatalog =>
      _brandChoice.isNotEmpty && _brandChoice != 'Otra marca' && _equipmentType != 'Consola';

  static const Map<String, List<String>> _brandsByType = {
    'Teléfono': ['Apple','Samsung','Xiaomi','Redmi','POCO','Motorola','Huawei','Honor','OPPO','vivo','iQOO','Realme','OnePlus','Google','Nothing','Nokia','ZTE','TCL','Tecno','Infinix','Sony','ASUS','Otra marca'],
    'Tablet': ['Apple','Samsung','Xiaomi','Huawei','Lenovo','Microsoft','Amazon','Honor','Otra marca'],
    'Computadora': ['HP','Dell','Lenovo','ASUS','Acer','Apple','MSI','Microsoft','Huawei','Gigabyte','Otra marca'],
    'Consola': ['Sony','Microsoft','Nintendo','Valve','Otra marca'],
    'Otro equipo': ['Otra marca'],
  };
  List<String> get _availableBrands => _brandsByType[_equipmentType] ?? const ['Otra marca'];
  void _changeEquipmentType(String? value) {
    if (value == null) return;
    setState(() {
      _equipmentType = value;
      _brandChoice = '';
      _brand.clear();
      _modelChoice = '';
      _model.clear();
      _consolePart = 'Consola';
    });
    _loadDeviceCatalog();
  }
  void _changeBrand(String? value) {
    if (value == null) return;
    setState(() {
      _brandChoice = value;
      if (value != 'Otra marca') {
        _brand.text = value;
      } else {
        _brand.clear();
      }
      _modelChoice = '';
      _model.clear();
      _consolePart = 'Consola';
    });
    _loadDeviceCatalog();
  }
  final _model = TextEditingController();
  final _modelCode = TextEditingController();
  final _failure = TextEditingController();
  final _condition = TextEditingController();
  final _accessories = TextEditingController(text: 'Equipo solamente');
  final _technician = TextEditingController();
  bool _techniciansEnabled = false;
  List<String> _technicianNames = <String>[];
  final _imei = TextEditingController();
  final _serial = TextEditingController();
  final _labor = TextEditingController(text: '0');
  final _parts = TextEditingController(text: '0');
  final _discount = TextEditingController(text: '0');
  final _deposit = TextEditingController(text: '0');
  final _notes = TextEditingController();
  final _accessValue = TextEditingController();
  String _accessType = 'none';
  List<int> _patternNodes = [];
  int _patternReset = 0;
  List<Map<String, Object?>> _clients = [];
  List<Map<String, Object?>> _services = [];
  List<Map<String, Object?>> _warrantyTypes = [];
  int? _clientId;
  bool _quickCustomer = true;
  final _quickCustomerName = TextEditingController();
  final _quickCustomerWhatsapp = TextEditingController();
  final _orderContactPhone = TextEditingController();
  String _contactType = 'DIRECT';
  TimeOfDay? _pickupTime;
  Map<String, Object?>? get _selectedClient { for (final client in _clients) { if (client['id'] == _clientId) return client; } return null; }
  String get _registeredClientPhone { final client = _selectedClient; final phone = _str(client?['phone']).trim(); return phone.isNotEmpty ? phone : _str(client?['whatsapp']).trim(); }
  String _serviceName = 'Diagnóstico';
  final String _depositMethod = 'EFECTIVO';
  bool _saving = false;
  bool _loading = true;
  final List<File> _receptionEvidenceFiles = <File>[];
  final List<String> _receptionEvidenceCaptions = <String>[];
  int? _createdOrderId;
  int _receptionEvidenceSaved = 0;
  bool _accessSaved = false;

  Map<String, Object?>? get _selectedService {
    for (final service in _services) {
      if (service['name'] == _serviceName) return service;
    }
    return null;
  }
  Map<String, Object?>? get _selectedWarrantyType {
    final id = _str(_selectedService?['warranty_type_id']);
    if (id.isEmpty) return null;
    for (final type in _warrantyTypes) {
      if (_str(type['id']) == id) return type;
    }
    return null;
  }
  String get _chargeMode => _str(_selectedService?['charge'], 'NONE');
  bool get _isDiagnosis => _serviceName == 'Diagnóstico';

  void _applyServiceDefaults() {
    final fixed = _num(_selectedService?['fixed']);
    _labor.text = !_isDiagnosis && _chargeMode == 'FIXED'
        ? fixed.toStringAsFixed(2)
        : '0';
    _parts.text = '0';
    _discount.text = '0';
    _deposit.text = '0';
  }

  @override
  void initState() {
    super.initState();
    _technician.text = widget.store.authenticatedUser?.displayName ?? 'Administrador';
    _loadClients();
    _loadDeviceCatalog();
  }

  Future<void> _loadDeviceCatalog() async {
    try {
      final rows = await widget.store.db.query(
        'device_catalog',
        columns: ['device_type', 'model'],
        where: "brand=? AND active=1",
        whereArgs: [_brandChoice == 'Honor' ? 'HONOR' : _brandChoice == 'Realme' ? 'realme' : _brandChoice == 'Tecno' ? 'TECNO' : _brandChoice],
        orderBy: 'device_type, sort_order',
      );
      final loaded = <String, List<String>>{};
      for (final row in rows) {
        final type = row['device_type']?.toString() ?? '';
        final model = row['model']?.toString() ?? '';
        if (type.isEmpty || model.isEmpty) continue;
        (loaded[type] ??= <String>[]).add(model);
      }
      if (mounted) setState(() => _appleModels[_equipmentType] = loaded[_equipmentType] ?? <String>[]);
    } catch (_) {
      // Keep the bundled fallback catalog if the local catalog cannot be read.
    }
  }

  Future<void> _loadClients() async {
    try {
      final rows = await widget.store.clients();
      final license = await MultibranchLicenseService.shared.restore();
      final settings = await Future.wait([
        widget.store.setting('orders.services', fallback: ''),
        widget.store.setting('warranty.types', fallback: '[]'),
        widget.store.setting('workshop.technicians', fallback: '[]'),
      ]);
      List<String> technicianNames = <String>[];
      try { technicianNames = (jsonDecode(settings[2]) as List).whereType<String>().toList(); } catch (_) {}
      final techniciansEnabled = license?.supportsTechnicianRoster == true;
      final rawServices = settings[0];
      List<Map<String, Object?>> services = [];
      List<Map<String, Object?>> warrantyTypes = [];
      try {
        warrantyTypes = (jsonDecode(settings[1]) as List)
            .map((entry) => Map<String, Object?>.from(entry as Map)).toList();
      } catch (_) {}
      try {
        if (rawServices.isNotEmpty) {
          services = (jsonDecode(rawServices) as List)
              .map((entry) => Map<String, Object?>.from(entry as Map)).toList();
        }
      } catch (_) {}
      if (services.isEmpty) {
        services = [
          {'name':'Diagnóstico','charge':'NONE','initial':'DIAGNOSTICO','fixed':0.0,'warranty_type_id':''},
          {'name':'Cambio de pantalla','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
          {'name':'Cambio de batería','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
          {'name':'Centro de carga','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
          {'name':'Liberación / IMEI','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
          {'name':'Mantenimiento','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
          {'name':'Otro servicio','charge':'DEPOSIT','initial':'REGISTRADO','fixed':0.0,'warranty_type_id':''},
        ];
      }
      if (!mounted) return;
      setState(() {
        _clients = rows;
        _services = services;
        _warrantyTypes = warrantyTypes;
        _techniciansEnabled = techniciansEnabled;
        _technicianNames = technicianNames;
        if (techniciansEnabled && technicianNames.isNotEmpty && !technicianNames.contains(_technician.text)) _technician.text = technicianNames.first;
        _serviceName = services.any((s) => s['name'] == _serviceName)
            ? _serviceName : 'Diagnóstico';
        _applyServiceDefaults();
        if (!_quickCustomer && _clientId == null && rows.isNotEmpty) _clientId = rows.first['id'] as int;
        _loading = false;
      });
    } catch (error) {
      if (mounted) setState(() => _loading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudieron cargar los clientes: $error')),
        );
      }
    }
  }

  @override
  void dispose() {
    for (final c in [_brand,_model,_modelCode,_failure,_condition,_accessories,_technician,_imei,
      _serial,_labor,_parts,_discount,_deposit,_notes,_accessValue,_orderContactPhone,
      _quickCustomerName,_quickCustomerWhatsapp]) {
      c.dispose();
    }
    for (var i = _receptionEvidenceSaved; i < _receptionEvidenceFiles.length; i++) {
      final file = _receptionEvidenceFiles[i];
      unawaited(() async { if (await file.exists()) await file.delete(); }());
    }
    super.dispose();
  }

  double _v(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.')) ?? 0;

  Future<void> _captureReceptionEvidence() async {
    if (_saving) return;
    try {
      final captured = await Navigator.of(context).push<List<XFile>>(
        MaterialPageRoute(builder: (_) => const OrderEvidenceCameraPage()),
      );
      if (!mounted || captured == null || captured.isEmpty) return;
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'evidence'));
      await dir.create(recursive: true);
      final staged = <File>[];
      for (var i = 0; i < captured.length; i++) {
        final source = File(captured[i].path);
        if (!await source.exists()) throw StateError('No se encontró la fotografía ${i + 1}.');
        final size = await source.length();
        if (size < 1 || size > 20 * 1024 * 1024) {
          throw StateError('Cada fotografía debe pesar entre 1 byte y 20 MB.');
        }
        final ext = p.extension(source.path).toLowerCase();
        final safeExt = const {'.jpg', '.jpeg', '.png', '.webp'}.contains(ext) ? ext : '.jpg';
        final target = File(p.join(dir.path,
          'reception_draft_${DateTime.now().microsecondsSinceEpoch}_${i + 1}$safeExt'));
        staged.add(await source.copy(target.path));
      }
      if (!mounted) return;
      final review = await showDialog<Map<String, Object?>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => EvidenceBatchReviewDialog(
          files: staged,
          requiredCategory: 'RECEPCION',
        ),
      );
      if (!mounted || review == null) {
        for (final file in staged) { if (await file.exists()) await file.delete(); }
        return;
      }
      final captions = (review['captions'] as List).cast<String>();
      setState(() {
        _receptionEvidenceFiles.addAll(staged);
        _receptionEvidenceCaptions.addAll(captions.map((caption) =>
          caption.trim().isEmpty ? 'Condición del equipo al momento de la recepción.' : caption.trim()));
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudieron preparar las evidencias de recepción: $error')),
        );
      }
    }
  }

  void _removeReceptionEvidence(int index) {
    if (_saving || index < _receptionEvidenceSaved || index >= _receptionEvidenceFiles.length) return;
    final file = _receptionEvidenceFiles.removeAt(index);
    _receptionEvidenceCaptions.removeAt(index);
    unawaited(() async { if (await file.exists()) await file.delete(); }());
    setState(() {});
  }

  Future<void> _createClient() async {
    final id = await Navigator.push<int>(
      context,
      MaterialPageRoute(builder: (_) => ClientFormDialog(store: widget.store)),
    );
    if (id == null || !mounted) return;
    await _loadClients();
    if (mounted) setState(() { _quickCustomer = false; _clientId = id; _contactType = 'DIRECT'; _orderContactPhone.clear(); _pickupTime = null; });
  }

  Future<void> _choosePickupTime() async {
    final selected = await showTimePicker(context: context, initialTime: _pickupTime ?? TimeOfDay.now(), helpText: '¿A qué hora pasará el cliente?');
    if (selected != null && mounted) setState(() => _pickupTime = selected);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_receptionEvidenceFiles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('La recepción requiere al menos una fotografía del equipo.')),
      );
      return;
    }
    if (_contactType == 'PICKUP' && _pickupTime == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Selecciona la hora exacta en que pasará el cliente.')));
      return;
    }
    if (_contactType == 'FAMILY' || (!_quickCustomer && _contactType == 'DIRECT' && _registeredClientPhone.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Captura el número de contacto para esta orden.')));
      return;
    }
    if (!_quickCustomer && _clientId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selecciona o registra un cliente para continuar.')),
      );
      return;
    }
    if ((_accessType == 'password' || _accessType == 'pin') && _accessValue.text.trim().isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Captura el acceso o selecciona Sin acceso.'))); return; }
    if (_accessType == 'pattern' && _patternNodes.length < 4) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('El patrón debe contener al menos 4 puntos.'))); return; }
    if (_v(_labor) < 0 || _v(_parts) < 0 || _v(_discount) < 0 || _v(_deposit) < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Los importes no pueden ser negativos.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final existingOrderId = _createdOrderId;
      final orderId = existingOrderId ?? await widget.store.createOrder(
        clientId: _quickCustomer ? null : _clientId,
        quickCustomerName: _quickCustomer ? _quickCustomerName.text.trim() : '',
        quickCustomerWhatsapp: _quickCustomer ? _quickCustomerWhatsapp.text.trim() : '',
        serviceName: _serviceName,
        initialStatus: _isDiagnosis ? 'DIAGNOSTICO' : 'EN_REPARACION',
        equipmentType: _equipmentType, brand: _brand.text, model: _model.text,
        modelCode: _modelCode.text,
        failure: _failure.text, condition: _condition.text, accessories: _accessories.text,
        technician: _techniciansEnabled ? _technician.text : (widget.store.authenticatedUser?.displayName ?? 'Administrador'),
        labor: _isDiagnosis ? 0 : _v(_labor), parts: 0,
        discount: 0,
        deposit: _isDiagnosis || !_can('orders.pay') ? 0 : _v(_deposit),
        depositMethod: _depositMethod, notes: _notes.text, imei: _imei.text,
        serial: _serial.text, warrantyDays: 0, warrantyType: _selectedWarrantyType,
        contactType: _contactType,
        contactPhone: _contactType == 'DIRECT'
            ? (_quickCustomer ? _quickCustomerWhatsapp.text.trim() : (_registeredClientPhone.isNotEmpty ? _registeredClientPhone : _orderContactPhone.text.trim()))
            : (_contactType == 'FAMILY' ? _orderContactPhone.text.trim() : ''),
        pickupTime: _pickupTime == null ? '' : _pickupTime!.format(context),
        receptionEvidence: List.generate(_receptionEvidenceFiles.length, (index) => {
          'path': _receptionEvidenceFiles[index].path,
          'caption': _receptionEvidenceCaptions[index],
        }),
      );
      _createdOrderId = orderId;
      if (existingOrderId == null) _receptionEvidenceSaved = _receptionEvidenceFiles.length;
      if (!_accessSaved) {
        final credential = _accessType == 'pattern' ? jsonEncode(_patternNodes) : _accessValue.text;
        await widget.store.saveOrderAccess(orderId, _accessType, credential);
        _accessSaved = true;
      }
      if (mounted) widget.onCreated();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_createdOrderId == null
            ? 'No se pudo crear la orden: $error'
            : 'La orden quedó creada, pero falta guardar un dato complementario. Vuelve a intentar: $error')),
        );
      }
      if (mounted) setState(() => _saving = false);
    }
  }


  Widget _section(String title, String subtitle, IconData icon, List<Widget> children) =>
    GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: eShokInk)),
      const SizedBox(height: 10),
      ...children,
    ]));

  Widget _gap([double height = 10]) => SizedBox(height: height);

  Widget _twoFields(Widget first, Widget second) {
    if (MediaQuery.sizeOf(context).width < 520) {
      return Column(children: [first, _gap(10), second]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: first), const SizedBox(width: 10), Expanded(child: second),
    ]);
  }

  @override
  Widget build(BuildContext context) => PageFrame(child: Column(children: [
    const SizedBox(height: 4),
    Expanded(child: _loading
      ? const Center(child: CircularProgressIndicator())
      : Form(key: _form, child: ListView(children: [
        _section('Datos del cliente', '', Icons.person_outline, [
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<bool>(
                  value: true,
                  icon: Icon(Icons.bolt, size: 17),
                  label: Text('Cliente rápido'),
                ),
                ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.person_outline, size: 17),
                  label: Text('Cliente registrado'),
                ),
              ],
              selected: {_quickCustomer},
              onSelectionChanged: (selection) => setState(() {
                _quickCustomer = selection.first;
                _clientId = _quickCustomer ? null : (_clients.isNotEmpty ? _clients.first['id'] as int : null);
                _contactType = 'DIRECT';
                _orderContactPhone.clear();
                _pickupTime = null;
              }),
            ),
          ),
          _gap(10),
          if (_quickCustomer) ...[
            _field(_quickCustomerName, 'Nombre del cliente', required: true),
            _gap(8),
            _field(
              _quickCustomerWhatsapp,
              'WhatsApp del cliente (opcional)',
              hint: 'Puedes agregarlo ahora o después',
            ),
            _gap(6),
            _gap(10),
            AnimatedSelectField<String>(
              value: _contactType,
              label: '¿A qué número damos seguimiento?',
              options: const [
                AnimatedSelectOption('DIRECT', 'WhatsApp del cliente'),
                AnimatedSelectOption('FAMILY', 'Número de familiar / conocido'),
                AnimatedSelectOption('PICKUP', 'Pasa más tarde por el equipo'),
              ],
              onChanged: (value) => setState(() {
                _contactType = value;
                _orderContactPhone.clear();
                if (value != 'PICKUP') _pickupTime = null;
              }),
            ),
            if (_contactType == 'FAMILY') ...[
              _gap(8),
              _field(_orderContactPhone, 'Número / WhatsApp de familiar', required: true),
              const Text(
                'Este número se utiliza solo para esta orden.',
                style: TextStyle(fontSize: 10, color: Color(0xFF70677E)),
              ),
            ],
            if (_contactType == 'PICKUP') ...[
              _gap(8),
              OutlinedButton.icon(
                onPressed: _choosePickupTime,
                icon: const Icon(Icons.schedule),
                label: Text(_pickupTime == null
                    ? 'Elegir hora exacta de recogida'
                    : 'Pasará a las ${_pickupTime!.format(context)}'),
              ),
            ],
          ] else ...[
            Row(children: [
              Expanded(
                child: _clients.isEmpty
                    ? const Text('Todavía no hay clientes registrados.')
                    : AnimatedSelectField<int>(
                        value: _clientId,
                        label: 'Cliente registrado',
                        options: _clients.map((client) => AnimatedSelectOption(
                          client['id'] as int,
                          _str(client['name']),
                        )).toList(),
                        onChanged: (value) => setState(() {
                          _clientId = value;
                          _contactType = 'DIRECT';
                          _orderContactPhone.clear();
                          _pickupTime = null;
                        }),
                      ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Registrar cliente frecuente',
                onPressed: _createClient,
                icon: const Icon(Icons.person_add_alt_1),
              ),
            ]),
            if (_selectedClient != null) ...[
              _gap(8),
              if (_registeredClientPhone.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF5DF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE8CD91)),
                  ),
                  child: const Text(
                    'Falta número de contacto para este cliente. Puedes registrarlo aquí o elegir otra forma de comunicación.',
                    style: TextStyle(fontSize: 11, color: Color(0xFF805A20), fontWeight: FontWeight.w700),
                  ),
                )
              else
                Text(
                  'Contacto registrado: $_registeredClientPhone',
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700),
                ),
              _gap(8),
              AnimatedSelectField<String>(
                value: _contactType,
                label: 'Comunicación con el cliente',
                options: const [
                  AnimatedSelectOption('DIRECT', 'Número del cliente'),
                  AnimatedSelectOption('FAMILY', 'Número de familiar / conocido'),
                  AnimatedSelectOption('PICKUP', 'No tiene teléfono · pasa por él'),
                ],
                onChanged: (value) => setState(() {
                  _contactType = value;
                  _orderContactPhone.clear();
                  if (value != 'PICKUP') _pickupTime = null;
                }),
              ),
              if (_contactType == 'DIRECT' && _registeredClientPhone.isEmpty) ...[
                _gap(8),
                _field(_orderContactPhone, 'Número / WhatsApp del cliente', required: true),
                const Text(
                  'Al guardar la orden, este número también se guardará en la ficha del cliente.',
                  style: TextStyle(fontSize: 10, color: Color(0xFF70677E)),
                ),
              ],
              if (_contactType == 'FAMILY') ...[
                _gap(8),
                _field(_orderContactPhone, 'Número de familiar / conocido', required: true),
                const Text(
                  'Este número se utilizará únicamente para esta orden.',
                  style: TextStyle(fontSize: 10, color: Color(0xFF70677E)),
                ),
              ],
              if (_contactType == 'PICKUP') ...[
                _gap(8),
                OutlinedButton.icon(
                  onPressed: _choosePickupTime,
                  icon: const Icon(Icons.schedule),
                  label: Text(_pickupTime == null
                      ? 'Elegir hora exacta de recogida'
                      : 'Pasará a las ${_pickupTime!.format(context)}'),
                ),
                const Text(
                  'Este aviso pertenece solo a esta orden y no modifica la ficha del cliente.',
                  style: TextStyle(fontSize: 10, color: Color(0xFF70677E)),
                ),
              ],
            ],
          ],
        ]),
        _gap(),
        _section('Equipo y falla', '', Icons.devices_other_outlined, [
          AnimatedSelectField<String>(
            value: _equipmentType,
            label: 'Tipo de equipo',
            options: const ['Teléfono','Tablet','Computadora','Consola','Otro equipo']
              .map((value) => AnimatedSelectOption(value, value)).toList(),
            onChanged: _changeEquipmentType,
          ),
          _gap(),
          AnimatedSelectField<String>(
            value: _availableBrands.contains(_brandChoice) ? _brandChoice : null,
            guideActive: _brandChoice.isEmpty,
            label: 'Marca',
            hint: 'Selecciona una marca',
            options: _availableBrands.map((value) => AnimatedSelectOption(value, value)).toList(),
            onChanged: _changeBrand,
          ),
          if (_brandChoice == 'Otra marca') ...[
            _gap(),
            _field(_brand, 'Escribe la marca', required: true),
          ],
          if (_supportsControllerSelection) ...[
            _gap(),
            AnimatedSelectField<String>(
              value: _consolePart,
              label: '¿Qué se va a reparar?',
              options: const [
                AnimatedSelectOption('Consola', 'Consola'),
                AnimatedSelectOption('Mando', 'Mando'),
              ],
              onChanged: (value) => setState(() { _consolePart = value; _modelChoice = ''; _model.clear(); }),
            ),
          ],
          _gap(),
          if (_usesDeviceCatalog)
            AnimatedSelectField<String>(
              value: _appleModelOptions.contains(_modelChoice) ? _modelChoice : null,
              guideActive: _brandChoice.isNotEmpty && _modelChoice.isEmpty,
              label: _brandChoice == 'Apple' ? (_equipmentType == 'Teléfono' ? 'Modelo de iPhone' : _equipmentType == 'Tablet' ? 'Modelo de iPad' : 'Modelo de Mac') : 'Modelo de $_brandChoice',
              hint: 'Buscar y seleccionar modelo',
              options: _appleModelOptions.map((value) => AnimatedSelectOption(value, value)).toList(),
              onChanged: (value) => setState(() {
                _modelChoice = value;
                _model.text = value == 'Otro modelo' ? '' : value;
              }),
            )
          else if (_equipmentType == 'Consola' && _consoleModelOptions.isNotEmpty)
            AnimatedSelectField<String>(
              value: _consoleModelOptions.contains(_modelChoice) ? _modelChoice : null,
              label: _consolePart == 'Mando' ? 'Modelo del mando' : 'Modelo de consola',
              hint: 'Selecciona el modelo',
              options: _consoleModelOptions.map((value) => AnimatedSelectOption(value, value)).toList(),
              onChanged: (value) => setState(() { _modelChoice = value; _model.text = _modelChoice == 'Otro modelo' ? '' : _modelChoice; }),
            )
          else
            _field(_model, 'Modelo', required: true),
          _gap(6),
          _field(_modelCode, 'Modelo numérico (opcional)', hint: 'Ej. SM-G991B, XT... o código del fabricante'),
          if ((_equipmentType == 'Consola' && _consoleModelOptions.isNotEmpty) ||
              (_usesDeviceCatalog && _modelChoice == 'Otro modelo')) ...[
            _gap(4),
            _field(_model, 'Modelo personalizado (opcional)', onChanged: (_) => setState(() => _modelChoice = '')),
          ],
          _gap(),
          _field(_failure, '¿Qué falla presenta?', required: true, lines: 2),
        ]),
        _gap(),
        _section('Servicio', '', Icons.build_outlined, [
          AnimatedSelectField<String>(
            value: _serviceName,
            label: 'Servicio solicitado',
            options: _services.map((service) => AnimatedSelectOption(
              _str(service['name']), _str(service['name']),
            )).toList(),
            onChanged: (value) => setState(() {
              _serviceName = value;
              _applyServiceDefaults();
            }),
          ),
          if (!_isDiagnosis) ...[
            _gap(),
            _field(_labor, 'Total', number: true, onChanged: (_) => setState(() {})),
            if (_can('orders.pay')) ...[
              _gap(),
              _field(_deposit, 'Anticipo', number: true, onChanged: (_) => setState(() {})),
            ],
            _gap(6),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Restante: ${_money((_v(_labor) - _v(_deposit)).clamp(0, double.infinity))}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: eShokPurple),
              ),
            ),
            if (_chargeMode == 'FIXED')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Tarifa configurada: ${_money(_selectedService?['fixed'])}. Puedes ajustar el total.',
                  style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
          ],
          _gap(),
          if (_techniciansEnabled && _technicianNames.isNotEmpty)
            AnimatedSelectField<String>(
              value: _technicianNames.contains(_technician.text) ? _technician.text : _technicianNames.first,
              label: 'Técnico asignado',
              options: _technicianNames.map((name) => AnimatedSelectOption(name, name)).toList(),
              onChanged: (value) => setState(() => _technician.text = value),
            ),
          _gap(),
          Text('ACCESO DEL EQUIPO (OPCIONAL)', style: TextStyle(fontSize:10,letterSpacing:.7,fontWeight:FontWeight.w900,color:Theme.of(context).colorScheme.primary)),
          _gap(7),
          AnimatedSelectField<String>(
            value: _accessType,
            label: 'El cliente proporciona',
            options: const [
              AnimatedSelectOption('none', 'Sin acceso'),
              AnimatedSelectOption('password', 'Contraseña'),
              AnimatedSelectOption('pin', 'PIN'),
              AnimatedSelectOption('pattern', 'Patrón'),
            ],
            onChanged: (value) => setState(() {
              _accessType = value;
              _accessValue.clear();
              _patternNodes.clear();
              _patternReset++;
            }),
          ),
          if(_accessType=='password'||_accessType=='pin') ...[_gap(),TextFormField(controller:_accessValue,obscureText:true,keyboardType:_accessType=='pin'?TextInputType.number:TextInputType.visiblePassword,decoration:InputDecoration(labelText:_accessType=='pin'?'PIN del equipo':'Contraseña del equipo'))],
          if(_accessType=='pattern') ...[_gap(),PatternLockPad(key:ValueKey(_patternReset),onChanged:(v)=>_patternNodes=v),Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>setState(() { _patternNodes.clear(); _patternReset++; }),icon:const Icon(Icons.refresh),label:const Text('Borrar patrón')))],
          _gap(),
          _field(_notes, 'Notas internas', lines: 2),
        ]),
        _gap(),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Datos adicionales (opcionales)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
          subtitle: null,
          children: [
            _twoFields(_field(_imei, 'IMEI'), _field(_serial, 'Número de serie')),
            _gap(),
            _field(_condition, 'Estado físico / observaciones'),
            _gap(),
            _field(_accessories, 'Accesorios recibidos'),
          ],
        ),
        _gap(),
        _gap(),
        GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('Evidencia Inicial',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.onSurface))),
              SizedBox(
                width: 42,
                height: 42,
                child: IconButton.filledTonal(
                  tooltip: 'Agregar fotografía',
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: .18),
                    foregroundColor: Theme.of(context).colorScheme.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                  ),
                  onPressed: _saving ? null : _captureReceptionEvidence,
                  icon: const Icon(Icons.photo_camera_outlined, size: 21),
                ),
              ),
            ]),
            const SizedBox(height: 5),
            Text(
              _receptionEvidenceFiles.isEmpty ? 'Sin fotografías' : '${_receptionEvidenceFiles.length} fotografía(s)',
              style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            if (_receptionEvidenceFiles.isNotEmpty) ...[
              _gap(8),
              ...List.generate(_receptionEvidenceFiles.length, (index) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: ClipRRect(borderRadius: BorderRadius.circular(8),
                  child: Image.file(_receptionEvidenceFiles[index], width: 54, height: 54, fit: BoxFit.cover)),
                title: Text('Fotografía ${index + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                subtitle: Text(_receptionEvidenceCaptions[index], maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10)),
                trailing: index < _receptionEvidenceSaved
                  ? const Icon(Icons.check_circle, color: Color(0xFF258A62))
                  : IconButton(onPressed: _saving ? null : () => _removeReceptionEvidence(index),
                      tooltip: 'Quitar fotografía', icon: const Icon(Icons.close)),
              )),
            ],
          ]),
        ),
        _gap(8),
        _gap(8),
      ]))),
    const SizedBox(height: 10),
    Row(children: [
      Expanded(child: OutlinedButton(onPressed: _saving ? null : widget.onBack,
        child: const Text('Cancelar'))),
      const SizedBox(width: 10),
      Expanded(flex: 2, child: FilledButton.icon(
        onPressed: _saving || _loading || _clientId == null ? null : _save,
        icon: _saving ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check),
        label: Text(_saving ? 'Guardando orden…' : 'Crear orden'),
      )),
    ]),
  ]));
}


Widget _field(TextEditingController c, String label, {bool required = false, bool number = false, int lines = 1, String? hint, ValueChanged<String>? onChanged}) => TextFormField(
  controller: c, maxLines: lines, onChanged: onChanged, keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
  decoration: InputDecoration(labelText: label, hintText: hint, isDense: true), validator: required ? (v) => (v == null || v.trim().isEmpty) ? 'Campo requerido' : null : null,
);

 
class CustomerAuthorizationDialog extends StatefulWidget {
  const CustomerAuthorizationDialog({super.key});
  @override
  State<CustomerAuthorizationDialog> createState() => _CustomerAuthorizationDialogState();
}

class _CustomerAuthorizationDialogState extends State<CustomerAuthorizationDialog> {
  final authorizedBy = TextEditingController();
  final note = TextEditingController();
  String method = 'PRESENCIAL';

  @override
  void dispose() {
    authorizedBy.dispose();
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Autorización del cliente'),
    content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text(
        'Registra quién aprobó el diagnóstico y el presupuesto antes de iniciar la reparación o solicitar refacciones.',
        style: TextStyle(fontSize: 11, color: Color(0xFF81778D)),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: authorizedBy,
        decoration: const InputDecoration(labelText: 'Nombre de quien autoriza'),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        initialValue: method,
        decoration: const InputDecoration(labelText: 'Medio de autorización'),
        items: const [
          DropdownMenuItem(value: 'PRESENCIAL', child: Text('Presencial')),
          DropdownMenuItem(value: 'LLAMADA', child: Text('Llamada telefónica')),
          DropdownMenuItem(value: 'WHATSAPP', child: Text('WhatsApp')),
          DropdownMenuItem(value: 'OTRO', child: Text('Otro medio')),
        ],
        onChanged: (value) => setState(() => method = value ?? method),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: note,
        maxLines: 2,
        decoration: const InputDecoration(labelText: 'Nota / alcance autorizado'),
      ),
    ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(
        onPressed: () {
          if (authorizedBy.text.trim().isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Indica quién autorizó el servicio.'),
            ));
            return;
          }
          Navigator.pop(context, {
            'authorizedBy': authorizedBy.text.trim(),
            'method': method,
            'note': note.text.trim(),
          });
        },
        child: const Text('Guardar autorización'),
      ),
    ],
  );
}


class OrderDetailPage extends StatefulWidget {
  const OrderDetailPage({super.key, required this.store, required this.orderId});
  final LocalStore store;
  final int orderId;
  @override
  State<OrderDetailPage> createState() => _OrderDetailPageState();
}
class _OrderDetailPageState extends State<OrderDetailPage> with TickerProviderStateMixin {
  late Future<Map<String, Object?>?> _data;
  bool _evidenceInProgress = false;
  bool _exportingEvidence = false;
  bool _refreshingExpediente = false;
  late final AnimationController _statusGlowController;
  @override
  void initState() {
    super.initState();
    _statusGlowController = AnimationController(vsync: this, duration: const Duration(milliseconds: 1350))..repeat(reverse: true);
    _refresh();
    unawaited(_ensurePresetOrderStarted());
  }

  Future<void> _shareIntakeRecord(Map<String, Object?> order) async {
    try {
      if (_str(order['contact_type']) == 'PICKUP') {
        throw StateError('Esta orden se registró para recogida presencial y no tiene un contacto de WhatsApp asignado.');
      }
      final orderContact = _str(order['contact_phone']).trim();
      final source = orderContact.isNotEmpty
          ? orderContact
          : (_str(order['whatsapp']).trim().isNotEmpty
              ? _str(order['whatsapp']).trim()
              : _str(order['client_phone']).trim());
      final digits = source.replaceAll(RegExp(r'[^0-9]'), '');
      final phone = digits.length == 10
          ? '52$digits'
          : digits.length == 13 && digits.startsWith('521')
              ? '52${digits.substring(3)}'
              : digits;
      if (phone.length != 12 || !phone.startsWith('52')) {
        throw StateError('El cliente no tiene un número mexicano válido registrado para WhatsApp.');
      }

      final total = _num(order['total']);
      final paid = _num(order['paid']);
      final balance = (total - paid).clamp(0.0, double.infinity);
      final folio = _str(order['folio'], 'SIN-FOLIO');
      final message = 'Hola ${_str(order['client_name'], 'cliente')}. Te compartimos el comprobante digital de recepción de tu equipo. Folio: $folio.';

      // Render a real receipt image. WhatsApp receives the PNG as EXTRA_STREAM,
      // not only a click-to-chat URL with prefilled text.
      final purple = const PdfColor(0.42, 0.29, 0.71);
      final palePurple = const PdfColor(0.96, 0.94, 0.99);
      final ink = const PdfColor(0.12, 0.10, 0.17);
      final muted = const PdfColor(0.48, 0.45, 0.53);
      pw.Widget receiptLine(String label, String value) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: 25 * PdfPageFormat.mm,
              child: pw.Text(label, style: pw.TextStyle(
                color: muted, fontSize: 7.5, fontWeight: pw.FontWeight.bold,
              )),
            ),
            pw.Expanded(child: pw.Text(
              value.isEmpty ? 'No registrado' : value,
              style: pw.TextStyle(color: ink, fontSize: 8.5),
            )),
          ],
        ),
      );

      final document = pw.Document();
      document.addPage(pw.Page(
        pageFormat: const PdfPageFormat(
          80 * PdfPageFormat.mm,
          205 * PdfPageFormat.mm,
          marginAll: 5 * PdfPageFormat.mm,
        ),
        build: (_) => pw.Container(
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            border: pw.Border.all(color: purple, width: 1.2),
            borderRadius: pw.BorderRadius.circular(10),
          ),
          padding: const pw.EdgeInsets.all(10),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Center(child: pw.Text(
                'eShokFix',
                style: pw.TextStyle(color: purple, fontSize: 19, fontWeight: pw.FontWeight.bold),
              )),
              pw.SizedBox(height: 3),
              pw.Center(child: pw.Text(
                'COMPROBANTE DIGITAL DE RECEPCIÓN',
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(color: ink, fontSize: 8, fontWeight: pw.FontWeight.bold),
              )),
              pw.SizedBox(height: 7),
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(color: palePurple, borderRadius: pw.BorderRadius.circular(7)),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text('FOLIO', style: pw.TextStyle(color: muted, fontSize: 7, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 2),
                  pw.Text(folio, style: pw.TextStyle(color: purple, fontSize: 15, fontWeight: pw.FontWeight.bold)),
                  pw.SizedBox(height: 5),
                  pw.Text('${_str(order['brand'])} ${_str(order['model'])}'.trim(),
                    style: pw.TextStyle(color: ink, fontSize: 12, fontWeight: pw.FontWeight.bold)),
                ]),
              ),
              pw.SizedBox(height: 7),
              pw.Text('DATOS DEL CLIENTE', style: pw.TextStyle(color: purple, fontSize: 8, fontWeight: pw.FontWeight.bold)),
              receiptLine('Cliente', _str(order['client_name'])),
              receiptLine('Teléfono', _str(order['client_phone'])),
              receiptLine('WhatsApp', _str(order['whatsapp'])),
              pw.Divider(color: PdfColors.grey300),
              pw.Text('DATOS DE RECEPCIÓN', style: pw.TextStyle(color: purple, fontSize: 8, fontWeight: pw.FontWeight.bold)),
              receiptLine('Fecha', _date(order['received_at'])),
              receiptLine('Servicio', _str(order['service_name'], 'Diagnóstico')),
              receiptLine('Falla', _str(order['failure_description'], 'No especificada')),
              receiptLine('Condición', _str(order['condition_note'])),
              receiptLine('Accesorios', _str(order['accessories'])),
              pw.Divider(color: PdfColors.grey300),
              pw.Text('RESUMEN', style: pw.TextStyle(color: purple, fontSize: 8, fontWeight: pw.FontWeight.bold)),
              receiptLine('Total', _money(total)),
              receiptLine('Anticipo', _money(paid)),
              receiptLine('Restante', _money(balance)),
              pw.Spacer(),
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(color: palePurple, borderRadius: pw.BorderRadius.circular(7)),
                child: pw.Text(
                  'Este aviso digital confirma la recepción del equipo y los datos declarados al ingreso. El diagnóstico y cualquier trabajo adicional se comunicarán para su autorización. Conserve este comprobante para cualquier aclaración.',
                  textAlign: pw.TextAlign.justify,
                  style: pw.TextStyle(color: muted, fontSize: 7, lineSpacing: 1.4),
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Center(child: pw.Text(
                'Documento informativo · Sin firma requerida',
                style: pw.TextStyle(color: muted, fontSize: 6.5),
              )),
            ],
          ),
        ),
      ));

      PdfRaster? raster;
      await for (final page in Printing.raster(await document.save(), pages: const [0], dpi: 180)) {
        raster = page;
        break;
      }
      if (raster == null) {
        throw StateError('No se pudo generar la imagen del comprobante.');
      }

      // Save the exact PNG to the phone's Downloads folder first. WhatsApp's
      // click-to-chat URL reliably opens the customer's conversation with the
      // message prefilled; the user then attaches this downloaded image manually.
      final pngBytes = await raster.toPng();
      final safeFolio = folio.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final fileName = 'Comprobante-recepcion-$safeFolio.png';
      await const MethodChannel('com.eshokfix.mobile/inventory_export')
          .invokeMethod<String>('saveToDownloads', {
        'fileName': fileName,
        'mimeType': 'image/png',
        'bytes': pngBytes,
      });

      final uri = Uri.https('wa.me', '/$phone', {'text': message});
      final launched = await ExternalActivitySessionGuard.launchAndWaitForResume(
        () => launchUrl(uri, mode: LaunchMode.externalApplication),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(launched
              ? 'Comprobante guardado en Descargas. WhatsApp abrió la conversación; adjunta la imagen para enviarla.'
              : 'Comprobante guardado en Descargas, pero no se pudo abrir WhatsApp.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo generar o compartir el comprobante: $error')),
        );
      }
    }
  }

  Future<void> _printOrderLabel(Map<String, Object?> order) async {
    try {
      final settings = await Future.wait<String>([
        widget.store.setting('shop_name', fallback: ''),
        widget.store.setting('print.label_paper', fallback: '40x30'),
        widget.store.setting('print.label_density', fallback: 'medium'),
        widget.store.setting('print.label_show_client', fallback: '1'),
        widget.store.setting('print.label_show_service', fallback: '1'),
      ]);
      final width = settings[1] == '50x30' ? 50.0 : 40.0;
      final scale = settings[2] == 'high' ? 1.12 : settings[2] == 'low' ? .88 : 1.0;
      final doc = pw.Document();
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(width * PdfPageFormat.mm, 30 * PdfPageFormat.mm, marginAll: 1.5 * PdfPageFormat.mm),
        build: (_) => pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
          pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.center, children: [
              if (settings[0].trim().isNotEmpty) pw.Text(settings[0].trim(), style: pw.TextStyle(fontSize: 6.5 * scale, fontWeight: pw.FontWeight.bold)),
              pw.Text(_str(order['folio']), style: pw.TextStyle(fontSize: 8 * scale, fontWeight: pw.FontWeight.bold)),
              if (settings[3] == '1') pw.Text(_str(order['client_name']), maxLines: 1, style: pw.TextStyle(fontSize: 6.5 * scale)),
              pw.Text('${_str(order['brand'])} ${_str(order['model'])}'.trim(), maxLines: 1, style: pw.TextStyle(fontSize: 5.5 * scale)),
              if (settings[4] == '1') pw.Text(_str(order['service_name']), maxLines: 2, style: pw.TextStyle(fontSize: 6.5 * scale, fontWeight: pw.FontWeight.bold)),
            ])),
          pw.SizedBox(width: 1 * PdfPageFormat.mm),
          pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: 'ESHOKFIX:ORDER:${widget.orderId}',
            width: 17 * PdfPageFormat.mm, height: 17 * PdfPageFormat.mm),
        ]),
      ));
      await _printForDestination(widget.store, destination: 'label',
        onLayout: (_) async => doc.save(), name: 'Etiqueta-${_str(order['folio'])}.pdf');
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo crear la etiqueta: $error')),
        );
      }
    }
  }

  Future<void> _reprintOrderTicket(Map<String, Object?> order) async {
    try {
      final business = await _ticketBusinessInfo(widget.store);
      final ticketHeading = await widget.store.setting('print.ticket_heading', fallback: 'COMPROBANTE DE SERVICIO');
      final ticketFooter = await widget.store.setting('print.footer', fallback: 'Gracias por confiar en nuestro taller.');
      final serviceFormat = await widget.store.setting('print.service_format', fallback: 'thermal');
      final total = _num(order['total']);
      final paid = _num(order['paid']);
      final fullyPaid = total > 0 && paid >= total;
      final warrantyDays = _num(order['warranty_days']).round();
      final warrantyName = _str(order['warranty_record_type_name'],
          _str(order['warranty_type_name'], 'Garantía del local'));
      final warrantyCoverage = _str(order['warranty_record_coverage'], _str(order['warranty_coverage']));
      final warrantyClaim = _str(order['warranty_record_claim_process'], _str(order['warranty_claim_process']));
      final warrantyResolution = _str(order['warranty_record_resolution'], _str(order['warranty_resolution']));
      final warrantyConditions = _str(order['warranty_record_conditions'],
          _str(order['warranty_conditions'], _str(order['warranty_terms'])));
      final warrantyStart = _str(order['warranty_starts_at']).isNotEmpty
          ? _str(order['warranty_starts_at'])
          : _str(order['delivered_at']);
      final warrantyEnd = _str(order['warranty_ends_at']);
      final doc = pw.Document();
      doc.addPage(pw.Page(
        pageFormat: serviceFormat == 'half_letter_landscape'
            ? const PdfPageFormat(215.9 * PdfPageFormat.mm, 139.7 * PdfPageFormat.mm)
            : const PdfPageFormat(80 * PdfPageFormat.mm, 240 * PdfPageFormat.mm),
        margin: const pw.EdgeInsets.all(12),
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          ..._ticketBusinessHeader(business),
          pw.Center(child: pw.Text(ticketHeading, style: const pw.TextStyle(fontSize: 9))),
          pw.Divider(),
          pw.Text('Folio: ${_str(order['folio'])}'),
          pw.Text('Fecha: ${_date(DateTime.now().toIso8601String())}'),
          pw.Text('Cliente: ${_str(order['client_name'])}'),
          pw.Text('Equipo: ${_str(order['brand'])} ${_str(order['model'])}'),
          pw.Text('Servicio: ${_str(order['service_name'])}'),
          pw.Divider(),
          pw.Text('TOTAL: ${_money(total)}', style: const pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          if (fullyPaid)
            pw.Text('PAGADO EN SU TOTALIDAD', style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold))
          else
            pw.Text('ANTICIPO RECIBIDO: ${_money(paid)}', style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
          pw.Divider(),
          pw.Text(warrantyDays > 0
            ? 'GARANTÍA APLICADA: $warrantyName · $warrantyDays días'
            : 'SERVICIO SIN GARANTÍA',
            style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
          if (warrantyDays > 0 && warrantyStart.isNotEmpty)
            pw.Text('Inicio de garantía: ${_date(warrantyStart)}'),
          if (warrantyDays > 0 && warrantyEnd.isNotEmpty)
            pw.Text('Vigencia hasta: ${_date(warrantyEnd)}'),
          if (warrantyDays > 0 && warrantyCoverage.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Text('QUÉ CUBRE', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(warrantyCoverage, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (warrantyDays > 0 && warrantyClaim.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Text('CÓMO HACERLA VÁLIDA', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(warrantyClaim, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (warrantyDays > 0 && warrantyResolution.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Text('SOLUCIÓN APLICABLE', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(warrantyResolution, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (warrantyDays > 0 && warrantyConditions.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            pw.Text('CONDICIONES Y EXCLUSIONES', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(warrantyConditions, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (warrantyDays <= 0)
            pw.Text('Este servicio no cuenta con cobertura de garantía.', style: const pw.TextStyle(fontSize: 8)),
          pw.Divider(),
          pw.Center(child: pw.Text(ticketFooter)),
        ]),
      ));
      await ExternalActivitySessionGuard.run(() => _printForDestination(widget.store,
        destination: 'service',
        onLayout: (_) async => doc.save(),
        name: 'eShokFix-${_str(order['folio'])}-reimpresion.pdf',
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo reimprimir el ticket: $error')),
        );
      }
    }
  }

  DateTime? _warrantyStart(Map<String, Object?> order) {
    final warrantyAt = _str(order['warranty_starts_at']).trim();
    final started = warrantyAt.isNotEmpty ? warrantyAt : _str(order['delivered_at']).trim();
    if (started.isEmpty) return null;
    return DateTime.tryParse(started)?.toLocal();
  }

  int _remainingWarrantyDays(DateTime? expires) {
    if (expires == null) return 0;
    final seconds = expires.difference(DateTime.now()).inSeconds;
    return seconds <= 0 ? 0 : (seconds / Duration.secondsPerDay).ceil();
  }

  Future<void> _showWarrantyRecord(Map<String, Object?> order) async {
    final days = _num(order['warranty_days']).round();
    final start = _warrantyStart(order);
    final expires = start?.add(Duration(days: days));
    final remainingDays = _remainingWarrantyDays(expires);
    final now = DateTime.now();
    final expired = expires != null && !expires.isAfter(now);
    final status = days <= 0
        ? 'Sin garantía registrada'
        : start == null
            ? 'Pendiente de liquidación'
            : expired
                ? 'Garantía vencida'
                : 'Garantía vigente';
    final active = days > 0 && start != null && !expired;
    final color = days <= 0
        ? const Color(0xFF7650B5)
        : start == null
            ? const Color(0xFF8D8798)
            : expired
                ? const Color(0xFF7650B5)
                : const Color(0xFF278C70);
    final fireflyColor = active ? const Color(0xFF31A77D) : Theme.of(context).colorScheme.primary;
    final sheetBackground = Theme.of(context).colorScheme.surfaceContainerHigh;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: sheetBackground,
      builder: (sheetContext) => SafeArea(
        child: Stack(children: [
          Positioned.fill(child: IgnorePointer(child: _WarrantyFireflies(color: fireflyColor))),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 8),
                Center(child: Column(children: [
                  Icon(Icons.verified_user_rounded, color: color, size: 42),
                  const SizedBox(height: 8),
                  Text(status, textAlign: TextAlign.center,
                    style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 18)),
                ])),
                const SizedBox(height: 22),
              const SizedBox(height: 14),
              _warrantyDetailRow('Folio', _str(order['folio'])),
              _warrantyDetailRow('Equipo', '${_str(order['brand'])} ${_str(order['model'])}'.trim()),
              _warrantyDetailRow('Servicio', _str(order['service_name'], 'Diagnóstico')),
              _warrantyDetailRow('Cliente', _str(order['client_name'])),
              _warrantyDetailRow('Duración asignada', days > 0 ? '$days días' : 'No asignada'),
              _warrantyDetailRow('Inicio de garantía', start == null ? (days > 0 ? 'Al liquidar el servicio' : 'Sin registro') : _date(start.toIso8601String())),
              _warrantyDetailRow('Tiempo restante', expires == null ? 'Pendiente' : remainingDays > 0 ? '$remainingDays días' : 'Vencida'),
              if (_str(order['warranty_record_type_name'], _str(order['warranty_type_name'])).isNotEmpty) _warrantyDetailRow('Tipo de garantía', _str(order['warranty_record_type_name'], _str(order['warranty_type_name']))),
              if (_str(order['warranty_record_coverage'], _str(order['warranty_coverage'])).isNotEmpty) _warrantyDetailRow('Qué cubre', _str(order['warranty_record_coverage'], _str(order['warranty_coverage']))),
              if (_str(order['warranty_record_claim_process'], _str(order['warranty_claim_process'])).isNotEmpty) _warrantyDetailRow('Cómo hacerla válida', _str(order['warranty_record_claim_process'], _str(order['warranty_claim_process']))),
              if (_str(order['warranty_record_resolution'], _str(order['warranty_resolution'])).isNotEmpty) _warrantyDetailRow('Solución', _str(order['warranty_record_resolution'], _str(order['warranty_resolution']))),
              if (_str(order['warranty_record_conditions'], _str(order['warranty_conditions'], _str(order['warranty_terms']))).isNotEmpty) _warrantyDetailRow('Condiciones', _str(order['warranty_record_conditions'], _str(order['warranty_conditions'], _str(order['warranty_terms'])))),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => Navigator.pop(sheetContext),
                  icon: const Icon(Icons.check),
                  label: const Text('Cerrar consulta'),
                ),
              ),
              ],
            ),
          ),
        ]),
      ),
    );
  }

  Widget _deliveredWarrantyPanel(Map<String, Object?> order) {
    final days = _num(order['warranty_days']).round();
    final start = _warrantyStart(order);
    final expires = start?.add(Duration(days: days));
    final remainingDays = _remainingWarrantyDays(expires);
    final expired = expires != null && !expires.isAfter(DateTime.now());
    final pending = days > 0 && start == null;
    final active = days > 0 && start != null && !expired;
    final accent = days <= 0 ? const Color(0xFF7650B5)
        : pending ? const Color(0xFF8D8798)
        : expired ? const Color(0xFF7650B5) : const Color(0xFF278C70);
    final fireflyColor = active ? const Color(0xFF31A77D) : Theme.of(context).colorScheme.primary;
    final title = days <= 0 ? 'Sin garantía'
        : pending ? 'Garantía pendiente de inicio'
        : expired ? 'Garantía vencida' : 'Garantía vigente';
    final type = _str(order['warranty_record_type_name'],
        _str(order['warranty_type_name'], 'Garantía del servicio'));
    return AnimatedContainer(
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Stack(children: [
        Positioned.fill(child: IgnorePointer(child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: _WarrantyFireflies(color: fireflyColor),
        ))),
        Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Column(children: [
          Icon(active ? Icons.verified_user_rounded : Icons.shield_outlined, color: accent, size: 35),
          const SizedBox(height: 7),
          Text(title, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: accent)),
        ]),
        const SizedBox(height: 10),
        if (days > 0) ...[
          Text(type, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
            pending ? '$days días asignados. La vigencia inicia al liquidar el servicio.'
                : '$days días de cobertura${start != null ? ' · Desde ${_date(start.toIso8601String())}' : ''}',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text('Le quedan $remainingDays ${remainingDays == 1 ? 'día' : 'días'} de garantía',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: accent)),
            ),
        ] else
          const Text('Esta orden no tiene una garantía asignada.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Color(0xFF70677E))),
        if (_str(order['warranty_record_coverage'], _str(order['warranty_coverage'])).trim().isNotEmpty) ...[
          const SizedBox(height: 7),
          Text('Cobertura: ${_str(order['warranty_record_coverage'], _str(order['warranty_coverage']))}',
            textAlign: TextAlign.center,
            maxLines: 3, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface)),
        ],
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.center,
          child: TextButton.icon(
            onPressed: () => _showWarrantyRecord(order),
            icon: const Icon(Icons.open_in_new, size: 15),
            label: const Text('Ver garantía'),
            style: TextButton.styleFrom(foregroundColor: accent, visualDensity: VisualDensity.compact),
          ),
        ),
        ]),
      ]),
    );
  }

  Widget _warrantyDetailRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF81778D), fontWeight: FontWeight.w700))),
      const SizedBox(width: 12),
      Flexible(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontSize: 12, color: eShokInk, fontWeight: FontWeight.w800))),
    ]),
  );

  Widget _orderMoneyMini(String label, double amount, {bool emphasize = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TextStyle(fontSize: 9, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
      const SizedBox(height: 2),
      Text(_money(amount), style: TextStyle(fontSize: 12, color: emphasize ? Theme.of(context).colorScheme.secondary : Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w900)),
    ],
  );

  void _refresh() => _data = _loadOrderDetails();

  Future<Map<String, Object?>?> _loadOrderDetails() async {
    await widget.store.reconcileEvidenceCompliance(widget.orderId);
    return widget.store.order(widget.orderId);
  }

  @override
  void dispose() {
    _statusGlowController.dispose();
    super.dispose();
  }

  Future<void> _ensurePresetOrderStarted() async {
    try {
      final current = await widget.store.order(widget.orderId);
      if (current == null || !mounted || !_can('orders.manage')) return;
      final status = OrderWorkflow.normalizeStatus(_str(current['status']));
      final service = _str(current['service_name'], 'Diagnóstico').trim().toLowerCase();
      if (status != 'REGISTRADO' || service == 'diagnóstico') return;
      await widget.store.setOrderStatus(widget.orderId, 'EN_REPARACION');
      if (mounted) setState(_refresh);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo iniciar automáticamente el servicio preautorizado: $error')),
        );
      }
    }
  }

  Future<void> _refreshFromServer() async {
    if (_refreshingExpediente) return;
    setState(() => _refreshingExpediente = true);
    LecturaSyncResult? result;
    Object? syncError;
    try {
      result = await LecturaSyncService.shared.syncNow(widget.store);
    } catch (error) {
      syncError = error;
    }
    if (!mounted) return;
    await _ensurePresetOrderStarted();
    if (!mounted) return;
    setState(() {
      _refresh();
      _refreshingExpediente = false;
    });
    final message = syncError != null
        ? (syncError.toString().contains('Lectura ya está sincronizando')
            ? 'La sincronización ya está en curso. Se actualizó la vista local.'
            : 'No se pudo completar la sincronización. Los datos locales se conservaron.')
        : (result!.failed > 0 || result.unresolved > 0
            ? 'La orden se actualizó, pero quedan datos pendientes de sincronizar.'
            : 'Orden sincronizada y actualizada.');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  bool _can(String permission) => AuthService.can(widget.store.authenticatedUser?.role ?? '', permission);
  Future<void> _cancelOrder() async {
    final reason = TextEditingController();
    String method = 'EFECTIVO';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Cancelar orden'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Se reembolsará el importe neto cobrado y se registrará la salida en caja. Las refacciones ya consumidas no regresan al inventario. La acción no se puede deshacer.'),
          const SizedBox(height: 9),
          DropdownButtonFormField<String>(
            initialValue: method,
            decoration: const InputDecoration(labelText: 'Medio del reembolso'),
            items: const ['EFECTIVO', 'TRANSFERENCIA', 'TARJETA', 'OTRO']
              .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => setDialog(() => method = v ?? method),
          ),
          const SizedBox(height: 8),
          TextField(controller: reason, maxLines: 2,
            decoration: const InputDecoration(labelText: 'Motivo obligatorio')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Conservar orden')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancelar y reembolsar'),
          ),
        ],
      )),
    );
    if (confirmed != true) { reason.dispose(); return; }
    try {
      await widget.store.cancelOrder(
        widget.orderId, refundMethod: method, reason: reason.text,
      );
      if (mounted) setState(_refresh);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      reason.dispose();
    }
  }

  bool get _isInternalAdmin =>
      widget.store.authenticatedUser?.role.toUpperCase() == 'ADMIN';

  Future<void> _editIntakeRecord() async {
    if (!_isInternalAdmin) return;
    final pinController = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Acceso de administrador'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Esta herramienta interna permite corregir el registro y los importes de la orden. Confirma el PIN del administrador.'),
          const SizedBox(height: 12),
          TextField(
            controller: pinController,
            autofocus: true,
            obscureText: true,
            maxLength: 6,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'PIN de administrador'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, pinController.text.trim()), child: const Text('Verificar PIN')),
        ],
      ),
    );
    pinController.dispose();
    if (pin == null || !mounted) return;

    try {
      await AuthService(widget.store.db).verifyAdministratorPin(pin);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se autorizó la edición: $error')),
        );
      }
      return;
    }
    if (!mounted) return;

    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => InternalOrderEditorPage(
        store: widget.store,
        orderId: widget.orderId,
      ),
    ));
    if (mounted) setState(_refresh);
  }

  Future<void> _deleteOrderPermanently() async {
    if (!_can('orders.delete')) return;
    final pinController = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Verificación de administrador'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Ingresa el PIN de seis dígitos del administrador para habilitar la eliminación.'),
          const SizedBox(height: 12),
          TextField(
            controller: pinController,
            autofocus: true,
            obscureText: true,
            maxLength: 6,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'PIN de administrador'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, pinController.text.trim()), child: const Text('Verificar PIN')),
        ],
      ),
    );
    pinController.dispose();
    if (pin == null || !mounted) return;

    try {
      await AuthService(widget.store.db).verifyAdministratorPin(pin);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se autorizó la eliminación: $error')),
        );
      }
      return;
    }
    if (!mounted) return;

    final chargeEnabled = await widget.store.setting('orders.unrepairable_diagnostic_charge_enabled', fallback: '0') == '1';
    final charge = double.tryParse((await widget.store.setting('orders.unrepairable_diagnostic_charge', fallback: '0')).replaceAll(',', '.')) ?? 0;
    if (chargeEnabled && charge > 0 && !_can('orders.pay')) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No tienes permiso para cobrar el diagnóstico.')));
      return;
    }
    final order = await widget.store.order(widget.orderId);
    if (order == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: Color(0xFFB65E69), size: 34),
        title: const Text('Eliminar orden definitivamente'),
        content: Text(
          'Vas a eliminar la orden ${_str(order['folio'])}, sus evidencias, historial y garantía. Las refacciones consumidas se devolverán al inventario. Los movimientos de caja se conservarán para no alterar los cortes.\n\n'
          'Esta acción no se puede revertir. ¿Estás completamente seguro?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No, conservar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sí, eliminar definitivamente'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await widget.store.deleteOrderPermanently(widget.orderId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Orden ${_str(order['folio'])} eliminada.')),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo eliminar la orden: $error')),
        );
      }
    }
  }

  Future<String?> _deliveryEvidenceFlow() async {
    final existing = await widget.store.orderEvidence(widget.orderId);
    if (existing.any((item) => _str(item['category']) == 'ENTREGA')) return 'saved';
    if (!mounted) return null;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Evidencia de entrega'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Registra una fotografía del equipo al momento de entregarlo. Si ya tomaste la foto fuera de eShokFix, puedes cargarla desde tu galería o archivos.'),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'camera'),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Tomar foto ahora'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'gallery'),
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('Cargar imagen existente'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text('Cancelar')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'skip'),
            child: const Text('Continuar sin evidencia'),
          ),
        ],
      ),
    );
    if (choice == 'camera') {
      final saved = await _evidence(requiredCategory: 'ENTREGA');
      return saved ? 'saved' : null;
    }
    if (choice == 'gallery') {
      final saved = await _evidence(requiredCategory: 'ENTREGA', fromGallery: true);
      return saved ? 'saved' : null;
    }
    if (choice != 'skip' || !mounted) return null;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Continuar bajo tu responsabilidad'),
        content: const Text('La orden se podrá finalizar sin fotografía de entrega. Esta excepción quedará registrada en la auditoría con el usuario que la autoriza y se sincronizará. ¿Confirmas que el equipo ya fue entregado y deseas continuar?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Volver')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB88945)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sí, continuar'),
          ),
        ],
      ),
    );
    return confirmed == true ? 'skip' : null;
  }

  Future<void> _status(String status) async {
    var evidenceDecision = 'saved';
    if (status == 'ENTREGADO') {
      final decision = await _deliveryEvidenceFlow();
      if (decision == null) return;
      evidenceDecision = decision;
    }
    if (!mounted) return;
    final note = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text('Cambiar a ${OrderWorkflow.label(status)}'), content: TextField(controller: note, maxLines: 2, decoration: const InputDecoration(labelText: 'Nota del movimiento (opcional)')), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmar'))]));
    if (ok != true) return;
    try {
      await widget.store.setOrderStatus(
        widget.orderId,
        status,
        note: note.text,
        allowMissingDeliveryEvidence: evidenceDecision == 'skip',
      );
      if (status == 'ENTREGADO') unawaited(AppSoundService.play(AppSound.orderDelivered));
      if (mounted) setState(_refresh);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _notifyReady(Map<String, Object?> order) async {
    final evidenceDecision = await _deliveryEvidenceFlow();
    if (evidenceDecision == null || !mounted) return;
    try {
      await widget.store.setOrderStatus(
        widget.orderId,
        'LISTO',
        allowMissingDeliveryEvidence: evidenceDecision == 'skip',
      );
      final refreshed = await widget.store.order(widget.orderId);
      final phone = _str(refreshed?['whatsapp']).isNotEmpty ? _str(refreshed?['whatsapp']) : _str(refreshed?['client_phone']);
      final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
      final international = digits.length == 10 ? '52$digits' : digits;
      final message = 'Hola ${_str(refreshed?['client_name'], _str(order['client_name']))}. Tu equipo ${_str(refreshed?['brand'])} ${_str(refreshed?['model'])}, folio ${_str(refreshed?['folio'])}, ya está listo para recoger. ¡Te esperamos!';
      final uri = Uri.https('wa.me', '/$international', {'text': message});
      final launched = await ExternalActivitySessionGuard.launchAndWaitForResume(() => launchUrl(uri, mode: LaunchMode.externalApplication));
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          launched
              ? (evidenceDecision == 'skip'
                  ? 'Orden lista. Se registró que continuaste sin evidencia bajo tu responsabilidad; WhatsApp está abierto.'
                  : 'Evidencia de entrega guardada. Orden lista y WhatsApp abierto.')
              : (evidenceDecision == 'skip'
                  ? 'Orden lista sin evidencia. La excepción quedó registrada.'
                  : 'Orden lista. No se pudo abrir WhatsApp.'),
        )));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _diagnosis(String current, String notes) async {
    final d = TextEditingController(text: current), n = TextEditingController(text: notes);
    final result = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Diagnóstico técnico'), content: SizedBox(width: 480, child: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: d, maxLines: 4, decoration: const InputDecoration(labelText: 'Diagnóstico')), const SizedBox(height: 8), TextField(controller: n, maxLines: 3, decoration: const InputDecoration(labelText: 'Notas internas'))])), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar'))]));
    if (result == true) { await widget.store.updateDiagnosis(widget.orderId, d.text, n.text); if (mounted) setState(_refresh); }
  }
  Future<void> _sendDiagnosticReport(Map<String, Object?> order) async {
    final raw = await widget.store.setting('orders.services', fallback: '');
    if (!mounted) return;
    List<Map<String, Object?>> services = [];
    try {
      if (raw.isNotEmpty) {
        services = (jsonDecode(raw) as List)
            .map((entry) => Map<String, Object?>.from(entry as Map))
            .where((service) => service['name'] != 'Diagnóstico')
            .toList();
      }
    } catch (_) {}
    if (services.isEmpty) {
      services = [
        {'name': 'Cambio de pantalla', 'charge': 'DEPOSIT', 'fixed': 0.0},
        {'name': 'Cambio de batería', 'charge': 'DEPOSIT', 'fixed': 0.0},
        {'name': 'Centro de carga', 'charge': 'DEPOSIT', 'fixed': 0.0},
        {'name': 'Otro servicio', 'charge': 'DEPOSIT', 'fixed': 0.0},
      ];
    }
    final findings = TextEditingController(text: _str(order['diagnosis']));
    final recommendation = TextEditingController();
    final labor = TextEditingController(text: '0');
    final parts = TextEditingController(text: '0');
    final discount = TextEditingController(text: '0');
    final result = await Navigator.of(context).push<Map<String, Object?>>(
      MaterialPageRoute(
        builder: (_) => _DiagnosticReportPage(
          services: services,
          findings: findings,
          recommendation: recommendation,
          labor: labor,
          parts: parts,
          discount: discount,
        ),
      ),
    );
    if (result == null || !mounted) {
      findings.dispose(); recommendation.dispose(); labor.dispose(); parts.dispose(); discount.dispose();
      return;
    }
    try {
      final isRepairable = result['repairable'] == true;
      if (!isRepairable) {
        final evidenceSaved = await _evidence(requiredCategory: 'ENTREGA');
        if (!evidenceSaved || !mounted) return;
      }
      await widget.store.saveDiagnosticReport(
        widget.orderId,
        repairable: isRepairable,
        findings: _str(result['findings']),
        recommendation: _str(result['recommendation']),
        proposedService: _str(result['service']),
        labor: _num(result['labor']),
        parts: _num(result['parts']),
        discount: _num(result['discount']),
      );
      final refreshed = await widget.store.order(widget.orderId);
      final phone = _str(refreshed?['whatsapp']).isNotEmpty
          ? _str(refreshed?['whatsapp'])
          : _str(refreshed?['client_phone']);
      final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
      final international = digits.length == 10 ? '52$digits' : digits;
      final folio = _str(refreshed?['folio'], _str(order['folio']));
      final device = '${_str(refreshed?['brand'], _str(order['brand']))} ${_str(refreshed?['model'], _str(order['model']))}'.trim();
      final discountAmount = _num(result['discount']);
      final discountLine = result['discount_enabled'] == true && discountAmount > 0
          ? '\\nDescuento aplicado: -${_money(discountAmount)}'
          : '';
      final message = isRepairable
          ? 'Hola ${_str(refreshed?['client_name'], _str(order['client_name']))}. Te compartimos el resultado del diagnóstico de tu equipo $device, folio $folio.\\n\\nFalla(s) encontrada(s):\\n${_str(result['findings'])}\\n\\nReparación propuesta: ${_str(result['service'])}\\n${_str(result['recommendation'])}\\n\\nCosto de reparación: ${_money(_num(result['labor']))}$discountLine\\nTotal a pagar: ${_money(_num(result['labor']) - discountAmount)}\\n\\n¿Nos autorizas realizar esta reparación? Responde a este mensaje para registrar tu autorización.'
          : 'Hola ${_str(refreshed?['client_name'], _str(order['client_name']))}. Terminamos el diagnóstico de tu equipo $device, folio $folio.\\n\\nFalla(s) encontrada(s):\\n${_str(result['findings'])}\\n\\nResultado: No es posible realizar una reparación viable.\\nMotivo: ${_str(result['recommendation'])}\\n\\nTu equipo está disponible para recogerlo en el taller.';
      final uri = Uri.https('wa.me', '/${international.isEmpty ? '' : international}', {'text': message});
      final launched = await ExternalActivitySessionGuard.launchAndWaitForResume(
        () => launchUrl(uri, mode: LaunchMode.externalApplication),
      );
      if (launched) {
        final report = await widget.store.latestDiagnosticReport(widget.orderId);
        if (report != null) {
          await widget.store.markDiagnosticReportSent(report['id'] as int);
        }
      }
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(launched
              ? 'Se abrió WhatsApp con el informe listo para enviar.'
              : 'El informe quedó guardado, pero no se pudo abrir WhatsApp.'),
        ));
      }
    } catch (error) {
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo preparar el informe: $error')));
      }
    } finally {
      findings.dispose(); recommendation.dispose(); labor.dispose(); parts.dispose(); discount.dispose();
    }
  }

  Future<void> _createExtraFinding(Map<String, Object?> order) async {
    final description = TextEditingController();
    final recommendation = TextEditingController();
    final labor = TextEditingController(text: '0');
    final parts = TextEditingController(text: '0');
    final discount = TextEditingController(text: '0');
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Falla extra encontrada'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Registra el desperfecto no reportado al ingresar. Se enviará al cliente para autorización y no se sumará al total hasta que acepte.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
                const SizedBox(height: 12),
                TextField(controller: description, maxLines: 3, decoration: const InputDecoration(labelText: 'Falla encontrada', hintText: 'Describe el daño adicional')),
                const SizedBox(height: 8),
                TextField(controller: recommendation, maxLines: 2, decoration: const InputDecoration(labelText: 'Trabajo recomendado')),
                const SizedBox(height: 8),
                TextField(controller: labor, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Mano de obra'), onChanged: (_) => setD(() {})),
                const SizedBox(height: 8),
                TextField(controller: parts, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Refacciones'), onChanged: (_) => setD(() {})),
                const SizedBox(height: 8),
                TextField(controller: discount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Descuento'), onChanged: (_) => setD(() {})),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: Text('Cotización adicional: ${_money(_num(labor.text) + _num(parts.text) - _num(discount.text))}', style: const TextStyle(fontWeight: FontWeight.w900, color: eShokPurple))),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, {
                'description': description.text,
                'recommendation': recommendation.text,
                'labor': _num(labor.text),
                'parts': _num(parts.text),
                'discount': _num(discount.text),
              }),
              icon: const Icon(Icons.send),
              label: const Text('Guardar y notificar'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) {
      description.dispose(); recommendation.dispose(); labor.dispose(); parts.dispose(); discount.dispose();
      return;
    }
    try {
      final id = await widget.store.createExtraFinding(
        widget.orderId,
        description: _str(result['description']),
        recommendation: _str(result['recommendation']),
        labor: _num(result['labor']),
        parts: _num(result['parts']),
        discount: _num(result['discount']),
      );
      final refreshed = await widget.store.order(widget.orderId);
      final phone = _str(refreshed?['whatsapp']).isNotEmpty ? _str(refreshed?['whatsapp']) : _str(refreshed?['client_phone']);
      final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
      final international = digits.length == 10 ? '52$digits' : digits;
      final message = 'Hola ${_str(refreshed?['client_name'], _str(order['client_name']))}. Durante la reparación del equipo ${_str(refreshed?['brand'])} ${_str(refreshed?['model'])}, folio ${_str(refreshed?['folio'])}, encontramos una falla adicional:\n\n${_str(result['description'])}\n\nTrabajo recomendado: ${_str(result['recommendation'])}\n\nCotización adicional: ${_money(_num(result['labor']) + _num(result['parts']) - _num(result['discount']))}\n\n¿Autorizas que realicemos este trabajo? El importe solo se agregará al total si nos confirmas.';
      final uri = Uri.https('wa.me', '/$international', {'text': message});
      final launched = await ExternalActivitySessionGuard.launchAndWaitForResume(() => launchUrl(uri, mode: LaunchMode.externalApplication));
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(launched ? 'Se abrió WhatsApp. La falla extra quedó pendiente de autorización.' : 'La falla extra quedó guardada, pero no se pudo abrir WhatsApp.')));
      }
      if (id < 1) throw StateError('No se pudo guardar la falla adicional.');
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo registrar la falla extra: $error')));
    } finally {
      description.dispose(); recommendation.dispose(); labor.dispose(); parts.dispose(); discount.dispose();
    }
  }

  Future<void> _authorizeExtraFinding(int findingId) async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => const CustomerAuthorizationDialog(),
    );
    if (result == null) return;
    try {
      await widget.store.authorizeExtraFinding(
        findingId,
        authorizedBy: result['authorizedBy'] ?? '',
        method: result['method'] ?? 'PRESENCIAL',
      );
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Falla extra autorizada y agregada al total de la orden.')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _rejectExtraFinding(int findingId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Registrar rechazo del cliente'),
        content: const Text('¿Confirmas que el cliente no autorizó esta reparación adicional? No se agregará al total.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Volver')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Registrar rechazo')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.store.rejectExtraFinding(findingId);
      if (mounted) setState(_refresh);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _authorize() async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => const CustomerAuthorizationDialog(),
    );
    if (result == null) return;
    try {
      await widget.store.authorizeOrder(
        widget.orderId,
        authorizedBy: result['authorizedBy'] ?? '',
        method: result['method'] ?? 'PRESENCIAL',
        note: result['note'] ?? '',
      );
      if (mounted) setState(_refresh);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
      }
    }
  }

  Future<void> _convertDiagnostic(Map<String, Object?> order) async {
    final settings = await Future.wait([
      widget.store.setting('orders.services', fallback: ''),
      widget.store.setting('warranty.types', fallback: '[]'),
    ]);
    final raw = settings[0];
    List<Map<String, Object?>> warrantyTypes = [];
    try { warrantyTypes = (jsonDecode(settings[1]) as List).map((entry) => Map<String, Object?>.from(entry as Map)).toList(); } catch (_) {}
    if (!mounted) return;
    final diagnosticReport = await widget.store.latestDiagnosticReport(widget.orderId);
    if (!mounted) return;
    List<Map<String, Object?>> services = [];
    try {
      if (raw.isNotEmpty) {
        services = (jsonDecode(raw) as List)
            .map((entry) => Map<String, Object?>.from(entry as Map))
            .where((service) => service['name'] != 'Diagnóstico')
            .toList();
      }
    } catch (_) {}
    if (services.isEmpty) {
      services = [
        {'name':'Cambio de pantalla','charge':'DEPOSIT','fixed':0.0},
        {'name':'Cambio de batería','charge':'DEPOSIT','fixed':0.0},
        {'name':'Centro de carga','charge':'DEPOSIT','fixed':0.0},
        {'name':'Liberación / IMEI','charge':'DEPOSIT','fixed':0.0},
        {'name':'Otro servicio','charge':'PENDING','fixed':0.0},
      ];
    }
    String selected = services.any((service) => _str(service['name']) == _str(diagnosticReport?['proposed_service']))
        ? _str(diagnosticReport?['proposed_service'])
        : _str(services.first['name']);
    final totalController = TextEditingController(
      text: diagnosticReport == null
          ? (_str(services.first['charge']) == 'FIXED' ? _num(services.first['fixed']).toStringAsFixed(2) : '0')
          : _num(diagnosticReport['quote_labor']).toStringAsFixed(2),
    );
    final partsController = TextEditingController(text: _num(diagnosticReport?['quote_parts']).toStringAsFixed(2));
    final discountController = TextEditingController(text: _num(diagnosticReport?['quote_discount']).toStringAsFixed(2));
    final depositController = TextEditingController(text: '0');
    final result = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Autorizar reparación'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text(
                  'La autorización del cliente ya está registrada. Revisa la cotización enviada y captura el anticipo.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF81778D)),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: selected,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Servicio autorizado'),
                  items: services.map((service) => DropdownMenuItem(
                    value: _str(service['name']),
                    child: Text(_str(service['name'])),
                  )).toList(),
                  onChanged: (value) {
                    final next = services.firstWhere((service) => service['name'] == value);
                    setD(() {
                      selected = value ?? selected;
                      totalController.text = _str(next['charge']) == 'FIXED'
                          ? _num(next['fixed']).toStringAsFixed(2)
                          : '0';
                      partsController.text = '0';
                      discountController.text = '0';
                      depositController.text = '0';
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: totalController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Total'),
                  onChanged: (_) => setD(() {}),
                ),
                TextField(
                  controller: partsController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Refacciones'),
                  onChanged: (_) => setD(() {}),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: discountController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Descuento'),
                  onChanged: (_) => setD(() {}),
                ),
                if (_can('orders.pay')) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: depositController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Anticipo'),
                    onChanged: (_) => setD(() {}),
                  ),
                ],
                const SizedBox(height: 7),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Restante: ${_money((_num(totalController.text) + _num(partsController.text) - _num(discountController.text) - _num(depositController.text)).clamp(0, double.infinity))}',
                    style: const TextStyle(fontWeight: FontWeight.w900, color: eShokPurple),
                  ),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, {
                'service': selected,
                'warranty_type': (() {
                  final selectedService = services.firstWhere((service) => _str(service['name']) == selected, orElse: () => <String, Object?>{});
                  final typeId = _str(selectedService['warranty_type_id']);
                  for (final type in warrantyTypes) {
                    if (_str(type['id']) == typeId) return type;
                  }
                  return null;
                })(),
                'total': _num(totalController.text),
                'parts': _num(partsController.text),
                'discount': _num(discountController.text),
                'deposit': _can('orders.pay') ? _num(depositController.text) : 0.0,
              }),
              child: const Text('Confirmar y comenzar reparación'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) {
      totalController.dispose();
      partsController.dispose(); discountController.dispose(); depositController.dispose();
      return;
    }
    try {
      await widget.store.convertDiagnosticOrder(
        widget.orderId,
        serviceName: _str(result['service']),
        labor: _num(result['total']),
        parts: _num(result['parts']),
        discount: _num(result['discount']),
        deposit: _num(result['deposit']),
        paymentMethod: 'EFECTIVO',
        warrantyDays: 0,
        warrantyType: result['warranty_type'] is Map ? Map<String, Object?>.from(result['warranty_type'] as Map) : null,
      );
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Servicio autorizado y reparación iniciada.')),
        );
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      totalController.dispose();
      partsController.dispose(); discountController.dispose(); depositController.dispose();
    }
  }

  Future<void> _deliverUnrepairable() async {
    final order = await widget.store.order(widget.orderId);
    if (order == null || !mounted) return;
    final totalController = TextEditingController(text: '0');
    final receivedController = TextEditingController(text: '0');
    bool charge = false;
    bool saving = false;
    String? errorText;
    double amount() => double.tryParse(totalController.text.trim().replaceAll(',', '.')) ?? 0;
    double received() => double.tryParse(receivedController.text.trim().replaceAll(',', '.')) ?? 0;
    try {
      final delivered = await showDialog<bool>(
        context: context,
        barrierDismissible: !saving,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            final total = charge ? amount() : 0.0;
            final paid = charge ? received() : 0.0;
            final change = (paid - total).clamp(0, double.infinity).toDouble();
            return AlertDialog(
              title: const Text('Entregar equipo no reparable'),
              content: SingleChildScrollView(child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Folio ${_str(order['folio'])}', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF7A243E))),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: charge,
                    title: const Text('¿Cobrar el diagnóstico?'),
                    onChanged: saving ? null : (value) => setDialogState(() {
                      charge = value;
                      errorText = null;
                      if (value && receivedController.text.trim() == '0') {
                        receivedController.text = totalController.text;
                      }
                    }),
                  ),
                  if (charge) ...[
                    TextField(
                      controller: totalController,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setDialogState(() => errorText = null),
                      decoration: const InputDecoration(labelText: '¿Cuánto vas a cobrar?', prefixText: r'$ '),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: receivedController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setDialogState(() => errorText = null),
                      decoration: const InputDecoration(labelText: '¿Cuánto te están pagando?', prefixText: r'$ '),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF2ECFA),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Column(children: [
                        Row(children: [
                          const Expanded(child: Text('Total a cobrar')),
                          Text(_money(total), style: const TextStyle(fontWeight: FontWeight.w900)),
                        ]),
                        const SizedBox(height: 5),
                        Row(children: [
                          const Expanded(child: Text('Recibido')),
                          Text(_money(paid), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ]),
                        const Divider(height: 16),
                        Row(children: [
                          const Expanded(child: Text('Cambio', style: TextStyle(fontWeight: FontWeight.w900))),
                          Text(_money(change), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Color(0xFF278C70))),
                        ]),
                      ]),
                    ),
                  ] else
                    const Text('El equipo se entrega sin generar ningún cobro.', style: TextStyle(fontSize: 12)),
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(errorText!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ],
                ],
              )),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton.icon(
                  onPressed: saving ? null : () async {
                    if (charge) {
                      final due = amount();
                      final paidAmount = received();
                      if (!due.isFinite || due < 0 || !paidAmount.isFinite || paidAmount < 0) {
                        setDialogState(() => errorText = 'Captura importes válidos.');
                        return;
                      }
                      if (due > 0 && !_can('orders.pay')) {
                        setDialogState(() => errorText = 'Tu usuario no tiene permiso para registrar cobros.');
                        return;
                      }
                      if (paidAmount + 0.001 < due) {
                        setDialogState(() => errorText = 'El pago recibido no puede ser menor al total.');
                        return;
                      }
                    }
                    setDialogState(() => saving = true);
                    try {
                      await widget.store.deliverUnrepairableOrder(
                        (order['id'] as num).toInt(),
                        diagnosticCharge: charge ? amount() : 0,
                        paymentMethod: 'EFECTIVO',
                      );
                      if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                    } catch (error) {
                      setDialogState(() {
                        saving = false;
                        errorText = '$error';
                      });
                    }
                  },
                  icon: saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check_circle_outline),
                  label: const Text('Confirmar entrega'),
                ),
              ],
            );
          },
        ),
      );
      if (delivered == true && mounted) setState(_refresh);
    } finally {
      totalController.dispose();
      receivedController.dispose();
    }
  }

  Future<void> _payment(double balance) async {
    final order = await widget.store.order(widget.orderId);
    if (order == null || !mounted) return;
    await Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => OrderSettlementPage(
        store: widget.store,
        order: order,
        onSettled: () { if (mounted) setState(_refresh); },
      ),
    ));
    if (mounted) setState(_refresh);
  }

  Future<bool> _evidence({String? requiredCategory, bool fromGallery = false}) async {
    if (_evidenceInProgress) return false;
    setState(() => _evidenceInProgress = true);

    final stagedFiles = <File>[];
    final savedPaths = <String>{};
    try {
      // The camera is an in-app route. Leaving eShokFix from this route follows
      // the same logout rule as every other screen; no external-activity bypass.
      final List<File> selectedFiles;
      if (fromGallery) {
        final picked = await FilePicker.pickFiles(
          type: FileType.image,
        );
        if (!mounted || picked.isEmpty) return false;
        selectedFiles = picked.map((item) {
          final path = item.path;
          if (path == null || path.isEmpty) {
            throw StateError('No se pudo acceder a uno de los archivos seleccionados.');
          }
          return File(path);
        }).toList();
      } else {
        final captured = await Navigator.of(context).push<List<XFile>>(
          MaterialPageRoute(builder: (_) => const OrderEvidenceCameraPage()),
        );
        if (!mounted || captured == null || captured.isEmpty) return false;
        selectedFiles = captured.map((item) => File(item.path)).toList();
      }

      final docs = await getApplicationDocumentsDirectory();
      final evidenceDir = Directory(p.join(docs.path, 'evidence'));
      await evidenceDir.create(recursive: true);
      for (var index = 0; index < selectedFiles.length; index++) {
        final source = selectedFiles[index];
        if (!await source.exists()) {
          throw StateError('La cámara no entregó una fotografía válida.');
        }
        final size = await source.length();
        if (size < 1 || size > 20 * 1024 * 1024) {
          throw StateError('Cada fotografía debe pesar entre 1 byte y 20 MB.');
        }
        final extension = p.extension(source.path).toLowerCase();
        final safeExtension = const {'.jpg', '.jpeg', '.png', '.webp'}
                .contains(extension)
            ? extension
            : '.jpg';
        final destination = File(p.join(
          evidenceDir.path,
          'order_${widget.orderId}_${DateTime.now().microsecondsSinceEpoch}_${index + 1}$safeExtension',
        ));
        final staged = await source.copy(destination.path);
        stagedFiles.add(staged);
        if (await staged.length() != size) {
          throw StateError('No se pudo copiar completa la fotografía ${index + 1}.');
        }
      }
      if (!mounted) return false;

      final review = await showDialog<Map<String, Object?>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => EvidenceBatchReviewDialog(files: stagedFiles, requiredCategory: requiredCategory),
      );
      if (!mounted || review == null) return false;
      final captions = (review['captions'] as List).cast<String>();
      final category = _str(review['category'], 'GENERAL');

      for (var index = 0; index < stagedFiles.length; index++) {
        await widget.store.addEvidence(
          widget.orderId,
          stagedFiles[index].path,
          captions[index].trim(),
          category: category,
        );
        savedPaths.add(stagedFiles[index].path);
      }
      if (!mounted) return false;
      setState(_refresh);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            stagedFiles.length == 1
                ? 'Evidencia guardada. Se sincronizará cuando haya conexión.'
                : '${stagedFiles.length} evidencias guardadas. Se sincronizarán cuando haya conexión.',
          ),
        ),
      );
      return true;
    } catch (error) {
      if (mounted) {
        final partial = savedPaths.isEmpty
            ? ''
            : ' Se guardaron ${savedPaths.length} de las fotografías.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudieron guardar todas las evidencias: $error.$partial')),
        );
        if (savedPaths.isNotEmpty) setState(_refresh);
      }
      return false;
    } finally {
      for (final file in stagedFiles) {
        if (savedPaths.contains(file.path)) continue;
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {
          // Keep the original capture/save error visible.
        }
      }
      if (mounted) setState(() => _evidenceInProgress = false);
    }
  }
  Future<void> _previewEvidence(Map<String, Object?> evidence) async {
    final path = _str(evidence['file_path']);
    final file = File(path);
    if (path.isEmpty || !await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se encontró el archivo de esta evidencia.')),
        );
      }
      return;
    }
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Dialog.fullscreen(
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(
              _str(evidence['caption'], 'Evidencia de la orden'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15),
            ),
            leading: IconButton(
              tooltip: 'Cerrar imagen',
              onPressed: () => Navigator.pop(dialogContext),
              icon: const Icon(Icons.close),
            ),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 5,
              child: Image.file(
                file,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.broken_image_outlined, color: Colors.white70, size: 48),
                      SizedBox(height: 12),
                      Text(
                        'No se pudo abrir esta imagen.',
                        style: TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _deleteEvidence(Map<String, Object?> evidence) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar evidencia'),
        content: const Text('Esta acción administrativa eliminará la evidencia de la orden cerrada y quedará registrada en auditoría. ¿Continuar?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.store.deleteOrderEvidence(evidence['id'] as int);
      if (mounted) {
        setState(_refresh);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Evidencia eliminada por administrador.')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _exportEvidence(Map<String, Object?> evidence) async {
    if (_exportingEvidence) return;
    // Resolve the Navigator before the first await. The analyzer correctly
    // rejects looking it up from context after File.exists() has completed.
    final navigator = Navigator.of(context);
    final path = _str(evidence['file_path']);
    final file = File(path);
    if (path.isEmpty || !await file.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No se encontró el archivo que quieres exportar.')),
        );
      }
      return;
    }

    final extension = p.extension(path).toLowerCase();
    final mimeType = switch (extension) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      _ => null,
    };
    if (mimeType == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El formato de esta evidencia no se puede exportar como imagen.')),
        );
      }
      return;
    }

    final suggestedName = 'eShokFix_Orden_${widget.orderId}_${p.basename(path)}';
    final selectedName = await navigator.push<String>(
      MaterialPageRoute(
        builder: (_) => EvidenceExportPage(
          file: file,
          suggestedName: suggestedName,
        ),
      ),
    );
    if (!mounted || selectedName == null || selectedName.trim().isEmpty) return;

    setState(() => _exportingEvidence = true);
    try {
      final uri = await ExternalActivitySessionGuard.run(
        () => DatabaseBackupService().exportEvidence(
          sourcePath: file.path,
          suggestedName: selectedName.trim(),
          mimeType: mimeType,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uri == null
                ? 'Exportación cancelada.'
                : 'Evidencia guardada en la ubicación seleccionada.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo exportar la evidencia: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingEvidence = false);
    }
  }

  Widget _sectionLaunchButton(String title, IconData icon, Widget content) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: GlassCard(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: InkWell(borderRadius: BorderRadius.circular(12), onTap: () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailSectionPage(title: title, child: content)));
      }, child: Row(children: [
        Container(width: 40, height: 40, decoration: BoxDecoration(color: eShokPurpleLight.withValues(alpha: .28), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: Theme.of(context).colorScheme.secondary)),
        const SizedBox(width: 11), Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12))),
        const Icon(Icons.chevron_right, color: Color(0xFF9A90A5)),
      ]))),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    appBar: AppBar(
      title: const Text('Orden de servicio'),
      actions: [
        IconButton(
          tooltip: 'Sincronizar orden',
          onPressed: _refreshingExpediente ? null : _refreshFromServer,
          icon: _refreshingExpediente
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync),
        ),
        const SizedBox(width: 4),
      ],
    ),
    body: FutureBuilder<Map<String, Object?>?>(future: _data, builder: (context, snap) {
      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
      final o = snap.data;
      if (o == null) return const EmptyState(title: 'Orden no encontrada', message: 'El registro pudo haber sido eliminado.');
      final status = OrderWorkflow.normalizeStatus(_str(o['status']));
      final balance = (_num(o['total']) - _num(o['paid'])).clamp(0, double.infinity).toDouble();
      final missingEvidence = (jsonDecode(_str(o['evidence_missing_categories'], '[]')) as List).cast<String>();
      final evidenceNoticeActive = missingEvidence.isNotEmpty && _str(o['evidence_notice_deleted_at']).isEmpty &&
          const {'ENTREGADO', 'CANCELADO'}.contains(status);
      return ListView(padding: const EdgeInsets.all(16), children: [
        GlassCard(
          gradient: null,
          child: Stack(children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(_str(o['folio']), style: TextStyle(color: status == 'NO_REPARABLE' ? const Color(0xFF7A243E) : Theme.of(context).colorScheme.secondary, fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: .8))),
              if (status == 'ENTREGADO')
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE3F6EE),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: const Color(0xFF9BD9BD)),
                  ),
                  child: const Text('Entregado', style: TextStyle(
                    color: Color(0xFF278C70), fontSize: 11, fontWeight: FontWeight.w900,
                  )),
                )
              else if (status == 'NO_REPARABLE')
                Container(padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7), decoration: BoxDecoration(color: const Color(0xFFF4E7EB), borderRadius: BorderRadius.circular(22), border: Border.all(color: const Color(0xFFB77B8C))), child: const Text('No reparable', style: TextStyle(color: Color(0xFF7A243E), fontSize: 11, fontWeight: FontWeight.w900)))
              else
                StatusChip(status: status),
            ]),
            const SizedBox(height: 10),
            Text('${_str(o['brand'])} ${_str(o['model'])}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
            const SizedBox(height: 3),
            Text(_str(o['client_name']), style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text('Registrado: ${_date(o['received_at'])}', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Text('Servicio: ${_str(o['service_name'], 'Diagnóstico')}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
            if (_str(o['estimated_delivery_at']).trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Entrega estimada: ${_date(o['estimated_delivery_at'])}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _shareIntakeRecord(o),
                style: TextButton.styleFrom(
                  foregroundColor: status == 'ENTREGADO' ? const Color(0xFF278C70) : eShokPurple,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.receipt_long_outlined, size: 20),
                  SizedBox(width: 7),
                  Icon(Icons.share_outlined, size: 19),
                ]),
              ),
            ),
            if (_str(o['failure_description']).trim().isNotEmpty) ...[
              const SizedBox(height: 3),
              Text('Falla reportada', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              Text(_str(o['failure_description']), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w600)),
            ],
            if (_str(o['contact_type']) == 'PICKUP' && _str(o['pickup_time']).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text('Recogida acordada: ${_str(o['pickup_time'])}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF9A6A1C), fontWeight: FontWeight.w800)),
              ),
            if (_str(o['contact_type']) == 'FAMILY' && _str(o['contact_phone']).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Text('Contacto de esta orden: ${_str(o['contact_phone'])}',
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
              ),
            if (_num(o['total']) > 0 && status == 'ENTREGADO') ...[
              const SizedBox(height: 9),
              Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8), decoration: BoxDecoration(color: const Color(0xFFE8F8F2), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFA8DCCB))), child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.verified_rounded, color: Color(0xFF278C70), size: 19), SizedBox(width: 8), Text('PAGADO COMPLETO', style: TextStyle(color: Color(0xFF278C70), fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: .4))])),
            ] else if (_num(o['total']) > 0) ...[
              const SizedBox(height: 11),
              Container(width: double.infinity, padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9), decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12), border: Border.all(color: Theme.of(context).dividerColor)), child: Row(children: [Expanded(child: _orderMoneyMini('Total', _num(o['total']))), Expanded(child: _orderMoneyMini('Anticipo', _num(o['paid']))), Expanded(child: _orderMoneyMini('Restante', balance, emphasize: true))])),
            ],
            ]),
          ]),
        ),
        const SizedBox(height: 12),

        GlassCard(
          gradient: null,
          child: Stack(children: [
            if (status == 'NO_REPARABLE')
              const Positioned.fill(child: IgnorePointer(child: ClipRRect(
                borderRadius: BorderRadius.all(Radius.circular(18)),
                child: _WarrantyFireflies(color: Color(0xFFE6B7C4)),
              ))),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (status != 'ENTREGADO') ...[
            Row(
              mainAxisAlignment: const {'DIAGNOSTICO', 'ESPERANDO_AUTORIZACION', 'NO_REPARABLE'}.contains(status)
                  ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
              AnimatedBuilder(
                animation: _statusGlowController,
                builder: (context, child) {
                  final pulse = _statusGlowController.value;
                  final working = const {'DIAGNOSTICO', 'EN_REPARACION'}.contains(status);
                  final ready = status == 'LISTO';
                  final unrepairable = status == 'NO_REPARABLE';
                  final cancelled = status == 'CANCELADO';
                  final completed = status == 'ENTREGADO';
                  final accent = cancelled
                      ? const Color(0xFFD34F61)
                      : unrepairable
                          ? const Color(0xFF7A243E)
                          : ready
                          ? const Color(0xFF299B68)
                          : completed
                              ? const Color(0xFF278C70)
                              : status == 'DIAGNOSTICO'
                                  ? const Color(0xFF48A8E8)
                                  : status == 'ESPERANDO_AUTORIZACION'
                                      ? const Color(0xFF8D8798)
                                      : working
                                          ? const Color(0xFFB56BFF)
                                          : const Color(0xFF9A91A8);
                  return Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: working ? .10 : .13),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: accent.withValues(alpha: working ? .68 + pulse * .32 : .95),
                        width: working ? 1.5 + pulse * .8 : 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: working ? .30 + pulse * .42 : .16),
                          blurRadius: working ? 10 + pulse * 13 : 5,
                          spreadRadius: working ? .8 + pulse * 2.4 : 0,
                        ),
                      ],
                    ),
                    child: Transform.scale(
                      scale: status == 'DIAGNOSTICO' ? 1 + pulse * .18 : 1,
                      child: Icon(
                      status == 'NO_REPARABLE'
                          ? Icons.block_outlined
                          : status == 'DIAGNOSTICO'
                          ? Icons.search
                          : status == 'EN_REPARACION'
                              ? Icons.build_circle_outlined
                              : ready
                                  ? Icons.task_alt
                                  : completed
                                      ? Icons.check_circle
                                      : cancelled
                                          ? Icons.cancel_outlined
                                          : status == 'ESPERANDO_AUTORIZACION'
                                              ? Icons.hourglass_top
                                              : Icons.assignment_turned_in_outlined,
                      color: accent,
                      size: 25,
                    )),
                  );
                },
              ),
              if (!const {'DIAGNOSTICO', 'ESPERANDO_AUTORIZACION', 'NO_REPARABLE'}.contains(status)) ...[
                const SizedBox(width: 11),
                Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(OrderWorkflow.label(status),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
                    Text(
                      status == 'EN_REPARACION' && _str(o['authorization_method']) == 'SERVICIO_PREAUTORIZADO'
                          ? 'Servicio preautorizado desde la recepción. El técnico ya puede trabajar.'
                          : OrderWorkflow.description(status),
                      style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                )),
                StatusChip(status: status),
              ],
              ],
            ),
            const SizedBox(height: 13),
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: switch (status) {
                  'REGISTRADO' => .12,
                  'DIAGNOSTICO' => .25,
                  'ESPERANDO_AUTORIZACION' => .42,
                  'EN_REPARACION' => .68,
                  'LISTO' => .88,
                  'NO_REPARABLE' => .88,
                  'ENTREGADO' => 1,
                  _ => 0,
                },
                backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                color: status == 'NO_REPARABLE' ? const Color(0xFF7A243E) : status == 'DIAGNOSTICO' ? const Color(0xFF48A8E8) : status == 'ESPERANDO_AUTORIZACION' ? const Color(0xFF8D8798) : status == 'ENTREGADO' ? const Color(0xFF278C70) : status == 'CANCELADO' ? const Color(0xFFB65E69) : eShokPurple,
              ),
            ),
            const SizedBox(height: 13),
            if (status == 'NO_REPARABLE')
              const Center(
                child: Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    'NO REPARABLE',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFF7A243E),
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ),

            ],
            if (status == 'ENTREGADO') _deliveredWarrantyPanel(o),
            if (status == 'REGISTRADO' && _can('orders.manage') && _str(o['service_name']) == 'Diagnóstico')
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _status('DIAGNOSTICO'),
                  icon: const Icon(Icons.search),
                  label: const Text('Iniciar diagnóstico'),
                ),
              ),
            if (status == 'REGISTRADO' && _str(o['service_name']) != 'Diagnóstico')
              const Text('Activando automáticamente el trabajo preautorizado…', style: TextStyle(fontSize: 11, color: eShokPurple, fontWeight: FontWeight.w700)),
            if (status == 'DIAGNOSTICO' && _str(o['service_name']) == 'Diagnóstico' && _can('orders.manage')) ...[
              const SizedBox(height: 2),
              FutureBuilder<Map<String, Object?>?>(
                future: widget.store.latestDiagnosticReport(widget.orderId),
                builder: (context, reportSnap) {
                  final report = reportSnap.data;
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (report != null) ...[
                      Text(_str(report['findings']), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 5),
                      Text(
                        _str(report['outcome']) == 'REPAIRABLE'
                            ? 'COTIZACIÓN  ${_money(report['quote_total'])}'
                            : 'NO REPARABLE · PENDIENTE DE ENTREGA',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF7A243E)),
                      ),
                      Text(_str(report['report_status']) == 'OPENED' ? 'WhatsApp abierto para enviar el informe.' : 'Informe guardado, pendiente de enviar.',
                        style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => _sendDiagnosticReport(o),
                        icon: const Icon(Icons.send),
                        label: Text(report == null ? 'Finalizar diagnóstico y notificar' : 'Actualizar y enviar resultado'),
                      ),
                    ),
                  ]);
                },
              ),
            ],
            if (_str(o['service_name']) == 'Diagnóstico' && const {'ESPERANDO_AUTORIZACION', 'LISTO', 'NO_REPARABLE'}.contains(status)) ...[
              const SizedBox(height: 8),
              FutureBuilder<Map<String, Object?>?>(
                future: widget.store.latestDiagnosticReport(widget.orderId),
                builder: (context, reportSnap) {
                  final report = reportSnap.data;
                  if (report == null) return const SizedBox.shrink();
                  final repairable = _str(report['outcome']) == 'REPAIRABLE';
                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: repairable ? Theme.of(context).dividerColor : const Color(0xFFD8AAB8)),
                    ),
                    child: Column(
                      crossAxisAlignment: repairable ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                      children: [
                        Text(
                          repairable ? 'Diagnóstico enviado para autorización' : 'Diagnóstico: reparación no viable',
                          textAlign: repairable ? TextAlign.start : TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: repairable ? Theme.of(context).colorScheme.onSurface : const Color(0xFF7A243E),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          _str(report['findings']),
                          textAlign: repairable ? TextAlign.start : TextAlign.center,
                          style: const TextStyle(fontSize: 11),
                        ),
                        if (_str(report['recommendation']).isNotEmpty)
                          Text(
                            _str(report['recommendation']),
                            textAlign: repairable ? TextAlign.start : TextAlign.center,
                            style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        if (repairable)
                          Padding(
                            padding: const EdgeInsets.only(top: 7),
                            child: Text('COTIZACIÓN  ${_money(report['quote_total'])}',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
                          ),
                        if (!repairable)
                          const Text(
                            'El equipo no tiene reparación viable y está pendiente de devolución.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10, color: Color(0xFF7A243E)),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ],
            if (status == 'ESPERANDO_AUTORIZACION' && _can('orders.authorize')) ...[
              if (_str(o['authorization_status'], 'PENDING') == 'APPROVED') ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xFFEAF5EF), borderRadius: BorderRadius.circular(12)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('AUTORIZACIÓN REGISTRADA', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF258A62))),
                    Text('${_str(o['authorized_by'])} · ${_str(o['authorization_method'])}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  ]),
                ),
                if (_can('orders.manage')) ...[
                  const SizedBox(height: 9),
                  SizedBox(width: double.infinity, child: FilledButton.icon(
                    onPressed: () => _convertDiagnostic(o),
                    icon: const Icon(Icons.build),
                    label: const Text('Registrar servicio autorizado e iniciar reparación'),
                  )),
                ],
              ] else
                SizedBox(width: double.infinity, child: FilledButton.icon(
                  onPressed: _authorize,
                  icon: const Icon(Icons.verified_user_outlined),
                  label: const Text('Registrar autorización del cliente'),
                )),
            ],
            if (status == 'EN_REPARACION' && _can('orders.manage')) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _evidenceInProgress ? null : () => _evidence(),
                  icon: _evidenceInProgress
                      ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.photo_camera_back_outlined),
                  label: Text(_evidenceInProgress ? 'Guardando evidencias…' : 'Evidencias'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: eShokPurple,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    side: const BorderSide(color: eShokPurple),
                  ),
                ),
              ),
              const SizedBox(height: 9),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () => _createExtraFinding(o),
                icon: const Icon(Icons.add_alert_outlined),
                label: const Text('Reportar falla extra'),
              )),
              const SizedBox(height: 9),
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: _evidenceInProgress ? null : () => _notifyReady(o),
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('Finalizar trabajo y avisar al cliente'),
              )),
              const SizedBox(height: 8),
              FutureBuilder<List<Map<String, Object?>>>(
                future: widget.store.extraFindings(widget.orderId),
                builder: (context, findingsSnap) {
                  if (!findingsSnap.hasData || findingsSnap.data!.isEmpty) return const SizedBox.shrink();
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Fallas extra reportadas', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                    ...findingsSnap.data!.map((finding) => Container(
                      margin: const EdgeInsets.only(top: 7),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12), border: Border.all(color: Theme.of(context).dividerColor)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_str(finding['description']), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                        Text('${_str(finding['status']) == 'APPROVED' ? 'Autorizada' : _str(finding['status']) == 'REJECTED' ? 'Rechazada' : 'Pendiente de autorización'} · ${_money(finding['quote_total'])}', style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        if (_str(finding['status']) == 'PENDING' && _can('orders.authorize'))
                          Wrap(alignment: WrapAlignment.end, spacing: 4, children: [
                            TextButton.icon(
                              onPressed: () => _authorizeExtraFinding(finding['id'] as int),
                              icon: const Icon(Icons.verified, size: 16),
                              label: const Text('Autorizar'),
                            ),
                            TextButton.icon(
                              onPressed: () => _rejectExtraFinding(finding['id'] as int),
                              icon: const Icon(Icons.close, size: 16),
                              label: const Text('Rechazar'),
                            ),
                          ]),
                      ]),
                    )),
                  ]);
                },
              ),
            ],
            if (status == 'NO_REPARABLE' && _can('orders.manage')) ...[
              SizedBox(width: double.infinity, child: FilledButton.icon(
                onPressed: _deliverUnrepairable,
                icon: const Icon(Icons.assignment_return_outlined),
                label: const Text('Entregar equipo'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7A243E), foregroundColor: Colors.white),
              )),
            ],
            if (status == 'LISTO' && _can('orders.pay')) ...[
              FutureBuilder<int>(
                future: widget.store.orderWarrantyRecordCount(widget.orderId),
                builder: (context, warrantySnap) {
                  final settled = warrantySnap.data != null && warrantySnap.data! > 0;
                  if (settled) return const SizedBox.shrink();
                  return SizedBox(width: double.infinity, child: FilledButton.icon(
                    onPressed: () => _payment(balance),
                    icon: const Icon(Icons.point_of_sale_outlined),
                    label: const Text('Liquidar servicio y asignar garantía'),
                  ));
                },
              ),
            ],
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: () => _printOrderLabel(o),
              icon: const Icon(Icons.qr_code_2),
              label: const Text('Crear / imprimir etiqueta del equipo'),
            )),
            if (status == 'ENTREGADO') ...[
              const Center(child: Text('Esta orden ya fue entregada y está cerrada.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Color(0xFF258A62), fontWeight: FontWeight.w700))),
              if (balance <= 0.01 && _can('orders.view'))
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: SizedBox(width: double.infinity, child: OutlinedButton.icon(
                    onPressed: () => _reprintOrderTicket(o),
                    icon: const Icon(Icons.print_outlined),
                    label: const Text('Reimprimir ticket'),
                  )),
                ),
            ],
            if (evidenceNoticeActive) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF4E5),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: const Color(0xFFE6B86A)),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFF9A6415)),
                  const SizedBox(width: 9),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Evidencias faltantes al cerrar', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF80520F))),
                    Text(missingEvidence.map((category) => switch (category) {
                      'RECEPCION' => 'Recepción del equipo',
                      'DAÑO_PREVIO' => 'Ingreso / condición inicial',
                      'DIAGNOSTICO' => 'Diagnóstico',
                      'HALLAZGO_ADICIONAL' => 'Falla adicional',
                      'ENTREGA' => 'Condición de entrega',
                      _ => category,
                    }).join(' · '), style: const TextStyle(fontSize: 11, color: Color(0xFF80520F))),
                    const SizedBox(height: 3),
                    const Text('La orden está cerrada. Ya no se pueden agregar evidencias.', style: TextStyle(fontSize: 10, color: Color(0xFF80520F))),
                  ])),
                  if (_can('orders.evidence.admin'))
                    IconButton(
                      tooltip: 'Eliminar aviso (administrador)',
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        try {
                          await widget.store.deleteEvidenceComplianceNotice(widget.orderId);
                          if (mounted) setState(_refresh);
                        } catch (error) {
                          messenger.showSnackBar(SnackBar(content: Text('$error')));
                        }
                      },
                      icon: const Icon(Icons.delete_outline, color: Color(0xFF9A6415)),
                    ),
                ]),
              ),
            ],
            if (_can('orders.cancel') && status != 'ENTREGADO' && status != 'CANCELADO') ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: _cancelOrder,
                icon: const Icon(Icons.cancel_outlined, color: Color(0xFFB65E69)),
                label: const Text('Cancelar orden y registrar reembolso'),
              )),
            ],
            if (_can('orders.manage')) ...[
              const SizedBox(height: 6),
              Center(child: TextButton.icon(
                onPressed: () => _diagnosis(_str(o['diagnosis']), _str(o['notes'])),
                icon: const Icon(Icons.edit_note, size: 17),
                label: const Text('Editar notas y diagnóstico'),
              )),
            ],
          ]),
        ]),
        ),
        const SizedBox(height: 12),
        _sectionLaunchButton('Información de equipo', Icons.smartphone_outlined, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeading('Información del equipo'),
        const SizedBox(height: 8),
        GlassCard(child: Column(children: [
          _detail('Servicio', _str(o['service_name'], 'Diagnóstico')),
          _detail('Modelo numérico', _str(o['model_code'])),
          _detail('Falla reportada', _str(o['failure_description'])), _detail('Diagnóstico', _str(o['diagnosis'], 'Pendiente')), _detail('IMEI', _str(o['imei'], 'No registrado')), _detail('Serie', _str(o['serial'], 'No registrada')), _detail('Color', _str(o['color'], 'No registrado')), _detail('Accesorios', _str(o['accessories'], 'No registrados')), _detail('Estado físico', _str(o['condition_note'], 'No registrado')), _detail('Técnico', _str(o['technician'], 'Sin asignar')),
        ])),
        const SizedBox(height: 12),
        ])),
        _sectionLaunchButton('Evidencias', Icons.photo_library_outlined, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeading('Evidencias', subtitle: 'Registro, consulta y exportación de fotografías'),
        const SizedBox(height: 8),
        FutureBuilder<List<Map<String, Object?>>?>(
          future: widget.store.orderEvidence(widget.orderId),
          builder: (context, evidenceSnap) {
            if (evidenceSnap.connectionState == ConnectionState.waiting &&
                !evidenceSnap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (evidenceSnap.hasError) {
              return EmptyState(
                title: 'No se pudieron cargar las evidencias',
                message: '${evidenceSnap.error}',
              );
            }
            final rows = evidenceSnap.data ?? const <Map<String, Object?>>[];
            if (rows.isEmpty) {
              return const EmptyState(
                title: 'Sin evidencias',
                message: 'Las fotografías que tomes quedarán asociadas a esta orden.',
              );
            }
            return Column(
              children: rows.map((e) {
                final filePath = _str(e['file_path']);
                final evidenceFileAvailable =
                    filePath.isNotEmpty && File(filePath).existsSync();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GlassCard(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Tooltip(
                              message: evidenceFileAvailable
                                  ? 'Toca para ver la imagen en grande'
                                  : 'Toca para reintentar la sincronización',
                              child: Material(
                                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: evidenceFileAvailable
                                      ? () => _previewEvidence(e)
                                      : _refreshFromServer,
                                  child: SizedBox(
                                    width: 82,
                                    height: 82,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          if (evidenceFileAvailable)
                                            Image.file(
                                              File(filePath),
                                              fit: BoxFit.cover,
                                              errorBuilder: (_, _, _) => ColoredBox(
                                                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                                child: Icon(
                                                  Icons.broken_image_outlined,
                                                  color: Theme.of(context).colorScheme.secondary,
                                                ),
                                              ),
                                            )
                                          else
                                            ColoredBox(
                                              color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                              child: Center(
                                                child: Icon(
                                                  Icons.cloud_sync_outlined,
                                                  color: Theme.of(context).colorScheme.secondary,
                                                  size: 28,
                                                ),
                                              ),
                                            ),
                                          const Positioned(
                                            right: 4,
                                            bottom: 4,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: Colors.black54,
                                                shape: BoxShape.circle,
                                              ),
                                              child: Padding(
                                                padding: EdgeInsets.all(4),
                                                child: Icon(
                                                  Icons.zoom_in,
                                                  color: Colors.white,
                                                  size: 15,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _str(e['caption'], 'Evidencia'),
                                    style: const TextStyle(fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    switch (_str(e['category'], 'GENERAL')) {
                                      'RECEPCION' => 'Recepción del equipo',
                                      'DAÑO_PREVIO' => 'Daño previo al ingreso',
                                      'DIAGNOSTICO' => 'Hallazgos del diagnóstico',
                                      'HALLAZGO_ADICIONAL' => 'Falla adicional encontrada',
                                      'PROCESO' => 'Proceso de reparación',
                                      'ENTREGA' => 'Condición al entregar',
                                      _ => 'Evidencia general',
                                    },
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: eShokPurple),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    _date(e['created_at']),
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF8A8095),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    evidenceFileAvailable
                                        ? 'Toca la foto para ampliarla'
                                        : 'Foto pendiente. Toca para reintentar.',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF8A8095),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (const {'ENTREGADO', 'CANCELADO'}.contains(status) && _can('orders.evidence.admin'))
                              IconButton(
                                tooltip: 'Eliminar evidencia (administrador)',
                                onPressed: () => _deleteEvidence(e),
                                icon: const Icon(Icons.delete_outline, color: Color(0xFFB65E69)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: OutlinedButton.icon(
                            onPressed: _exportingEvidence || !evidenceFileAvailable
                                ? null
                                : () => _exportEvidence(e),
                            icon: _exportingEvidence
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.file_download_outlined, size: 17),
                            label: Text(_exportingEvidence ? 'Exportando…' : 'Exportar'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
        const SizedBox(height: 12),
        ])),
        _sectionLaunchButton('Historial de trabajo', Icons.history, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeading('Historial de la orden'), const SizedBox(height: 8),
        FutureBuilder<List<Map<String, Object?>>>(future: widget.store.orderEvents(widget.orderId), builder: (context, eventSnap) => Column(children: (eventSnap.data ?? []).map((e) => ListTile(dense: true, contentPadding: EdgeInsets.zero, leading: const Icon(Icons.radio_button_checked, color: eShokPurple, size: 18), title: Text(_str(e['description']), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)), subtitle: Text('${_date(e['created_at'])}  ·  ${_str(e['from_status']).isEmpty ? 'Inicio' : OrderWorkflow.label(_str(e['from_status']))} → ${_str(e['to_status']).isEmpty ? '—' : OrderWorkflow.label(_str(e['to_status']))}', style: const TextStyle(fontSize: 9)))).toList())),
        ])),
        if (_isInternalAdmin) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _editIntakeRecord,
            style: OutlinedButton.styleFrom(
              foregroundColor: eShokPurple,
              side: const BorderSide(color: eShokPurpleLight),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.edit_note_outlined),
            label: const Text('Editar registro de ingreso'),
          ),
        ],
        if (_can('orders.delete')) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _deleteOrderPermanently,
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFB65E69),
              side: const BorderSide(color: Color(0xFFD9A6AE)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: const Icon(Icons.delete_forever_outlined),
            label: const Text('Eliminar orden definitivamente'),
          ),
        ],
        const SizedBox(height: 25),
      ]);
    }),
  );
  Widget _detail(String label, String value) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 112, child: Text(label, style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant))), Expanded(child: Text(value.isEmpty ? 'No registrado' : value, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w700)))]));
}

 


class InternalOrderEditorPage extends StatefulWidget {
  const InternalOrderEditorPage({
    super.key,
    required this.store,
    required this.orderId,
  });

  final LocalStore store;
  final int orderId;

  @override
  State<InternalOrderEditorPage> createState() => _InternalOrderEditorPageState();
}

class _InternalOrderEditorPageState extends State<InternalOrderEditorPage> {
  final _formKey = GlobalKey<FormState>();
  final _clientName = TextEditingController();
  final _clientPhone = TextEditingController();
  final _clientWhatsapp = TextEditingController();
  final _brand = TextEditingController();
  final _model = TextEditingController();
  final _modelCode = TextEditingController();
  final _equipmentType = TextEditingController();
  final _service = TextEditingController();
  final _failure = TextEditingController();
  final _condition = TextEditingController();
  final _accessories = TextEditingController();
  final _imei = TextEditingController();
  final _serial = TextEditingController();
  final _labor = TextEditingController();
  final _parts = TextEditingController();
  final _discount = TextEditingController();
  final _paid = TextEditingController();
  final _warrantyDays = TextEditingController();
  String _paymentMethod = 'EFECTIVO';
  bool _loading = true;
  bool _saving = false;
  String _folio = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in [
      _clientName, _clientPhone, _clientWhatsapp, _brand, _model, _modelCode,
      _equipmentType, _service, _failure, _condition, _accessories,
      _imei, _serial, _labor, _parts, _discount, _paid, _warrantyDays,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  double _amount(TextEditingController controller) =>
      double.tryParse(controller.text.trim().replaceAll(',', '.')) ?? 0;

  double get _total =>
      (_amount(_labor) + _amount(_parts) - _amount(_discount))
          .clamp(0.0, double.infinity).toDouble();

  double get _remaining =>
      (_total - _amount(_paid)).clamp(0.0, double.infinity).toDouble();

  String _amountText(Object? value) =>
      ((value as num?)?.toDouble() ?? 0).toStringAsFixed(2);

  Future<void> _load() async {
    try {
      final order = await widget.store.order(widget.orderId);
      if (order == null) throw StateError('No se encontró el expediente.');
      if (!mounted) return;
      _folio = _str(order['folio']);
      _clientName.text = _str(order['client_name']);
      _clientPhone.text = _str(order['client_phone']);
      _clientWhatsapp.text = _str(order['whatsapp']);
      _brand.text = _str(order['brand']);
      _model.text = _str(order['model']);
      _modelCode.text = _str(order['model_code']);
      _equipmentType.text = _str(order['device_type'], 'Teléfono');
      _service.text = _str(order['service_name']);
      _failure.text = _str(order['failure_description']);
      _condition.text = _str(order['condition_note']);
      _accessories.text = _str(order['accessories']);
      _imei.text = _str(order['imei']);
      _serial.text = _str(order['serial']);
      _labor.text = _amountText(order['labor']);
      _parts.text = _amountText(order['parts_total']);
      _discount.text = _amountText(order['discount']);
      _paid.text = _amountText(order['paid']);
      _warrantyDays.text = _str(order['warranty_days'], '0');
      final paymentRows = await widget.store.db.query(
        'payments',
        columns: ['method'],
        where: 'order_id=?',
        whereArgs: [widget.orderId],
        orderBy: 'created_at DESC, id DESC',
        limit: 1,
      );
      if (paymentRows.isNotEmpty) {
        final savedMethod = _str(paymentRows.first['method'], 'EFECTIVO').toUpperCase();
        if (FinancialRules.paymentMethods.contains(savedMethod)) {
          _paymentMethod = savedMethod;
        }
      }
      setState(() => _loading = false);
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo cargar el editor interno: $error')),
      );
    }
  }

  InputDecoration _decoration(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint);

  Widget _field(
    TextEditingController controller,
    String label, {
    bool required = false,
    bool number = false,
    int lines = 1,
    String? hint,
    ValueChanged<String>? onChanged,
  }) => TextFormField(
    controller: controller,
    keyboardType: number
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    maxLines: lines,
    decoration: _decoration(label, hint: hint),
    validator: (value) {
      final text = value?.trim() ?? '';
      if (required && text.isEmpty) return 'Dato obligatorio.';
      if (number) {
        final parsed = double.tryParse(text.replaceAll(',', '.'));
        if (parsed == null || !parsed.isFinite || parsed < 0) {
          return 'Escribe un importe válido igual o mayor que cero.';
        }
      }
      return null;
    },
    onChanged: onChanged,
  );

  Widget _pair(Widget first, Widget second) {
    if (MediaQuery.sizeOf(context).width < 520) {
      return Column(children: [
        first,
        const SizedBox(height: 8),
        second,
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: first),
      const SizedBox(width: 12),
      Expanded(child: second),
    ]);
  }

  Widget _section(String title, String subtitle, IconData icon, List<Widget> children) =>
      GlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: Theme.of(context).colorScheme.secondary, size: 21),
            const SizedBox(width: 9),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Theme.of(context).colorScheme.onSurface)),
              if (subtitle.isNotEmpty)
                Text(subtitle, style: const TextStyle(fontSize: 10, color: Color(0xFF81778D))),
            ])),
          ]),
          const SizedBox(height: 14),
          ...children,
        ]),
      );

  Widget _financeSummary() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: eShokPurpleLight),
    ),
    child: Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('Total del servicio', style: TextStyle(fontSize: 12, color: Color(0xFF766D81), fontWeight: FontWeight.w700)),
        Text(_money(_total), style: const TextStyle(fontSize: 17, color: eShokInk, fontWeight: FontWeight.w900)),
      ]),
      const SizedBox(height: 7),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('Anticipo registrado', style: TextStyle(fontSize: 12, color: Color(0xFF766D81), fontWeight: FontWeight.w700)),
        Text(_money(_amount(_paid)), style: const TextStyle(fontSize: 13, color: eShokPurple, fontWeight: FontWeight.w900)),
      ]),
      const Divider(height: 16),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('Saldo pendiente', style: TextStyle(fontSize: 12, color: Color(0xFF766D81), fontWeight: FontWeight.w700)),
        Text(_money(_remaining), style: const TextStyle(fontSize: 16, color: eShokPurple, fontWeight: FontWeight.w900)),
      ]),
    ]),
  );

  Future<void> _save() async {
    if (_clientName.text.trim().isEmpty ||
        _brand.text.trim().isEmpty ||
        _model.text.trim().isEmpty ||
        _service.text.trim().isEmpty ||
        _failure.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Completa cliente, marca, modelo, servicio y falla antes de guardar.')),
      );
      return;
    }
    if (!_formKey.currentState!.validate()) return;
    final amounts = [_amount(_labor), _amount(_parts), _amount(_discount), _amount(_paid)];
    if (amounts.any((value) => !value.isFinite || value < 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Revisa los importes. Deben ser valores válidos y no negativos.')),
      );
      return;
    }
    if (_amount(_discount) > _amount(_labor) + _amount(_parts)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('El descuento no puede superar mano de obra más refacciones.')),
      );
      return;
    }
    if (_amount(_paid) > _total) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('El anticipo no puede superar el total del servicio.')),
      );
      return;
    }
    final warrantyDays = int.tryParse(_warrantyDays.text.trim());
    if (warrantyDays == null || warrantyDays < 0 || warrantyDays > 3650) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('La garantía debe ser de 0 a 3650 días.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.store.updateOrderIntakeRecord(
        orderId: widget.orderId,
        clientName: _clientName.text,
        clientPhone: _clientPhone.text,
        clientWhatsapp: _clientWhatsapp.text,
        brand: _brand.text,
        model: _model.text,
        modelCode: _modelCode.text,
        equipmentType: _equipmentType.text,
        serviceName: _service.text,
        failure: _failure.text,
        condition: _condition.text,
        accessories: _accessories.text,
        imei: _imei.text,
        serial: _serial.text,
        labor: _amount(_labor),
        parts: _amount(_parts),
        discount: _amount(_discount),
        targetPaid: _amount(_paid),
        paymentMethod: _paymentMethod,
        warrantyDays: warrantyDays,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Registro y datos financieros actualizados.')),
      );
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudieron guardar los cambios: $error')),
      );
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    child: Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Editor interno'),
          Text(
            _folio.isEmpty ? 'Herramienta privada de administración' : '$_folio · Herramienta privada',
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ]),
        bottom: const TabBar(
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(icon: Icon(Icons.person_outline), text: 'Cliente'),
            Tab(icon: Icon(Icons.devices_other_outlined), text: 'Equipo'),
            Tab(icon: Icon(Icons.build_outlined), text: 'Servicio'),
            Tab(icon: Icon(Icons.payments_outlined), text: 'Finanzas'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF6E7),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: const Color(0xFFE9D2A3)),
                ),
                child: const Row(children: [
                  Icon(Icons.lock_outline, color: Color(0xFF9A6A28), size: 17),
                  SizedBox(width: 8),
                  Expanded(child: Text(
                    'Área privada de pruebas. Los cambios quedan auditados y los ajustes de anticipo generan su movimiento de caja.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF735628), height: 1.3),
                  )),
                ]),
              ),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: TabBarView(children: [
                    ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      children: [
                        _section('Datos del cliente', 'Contacto asociado al expediente', Icons.person_outline, [
                          _field(_clientName, 'Nombre del cliente', required: true),
                          const SizedBox(height: 12),
                          _field(_clientPhone, 'Teléfono'),
                          const SizedBox(height: 12),
                          _field(_clientWhatsapp, 'WhatsApp de destino', hint: '10 dígitos o +52'),
                        ]),
                      ],
                    ),
                    ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      children: [
                        _section('Identificación del equipo', 'Datos del dispositivo recibido', Icons.devices_other_outlined, [
                          _pair(
                            _field(_brand, 'Marca', required: true),
                            _field(_model, 'Modelo', required: true),
                          ),
                          const SizedBox(height: 12),
                          _field(_modelCode, 'Modelo numérico (opcional)', hint: 'Ej. SM-G991B, XT... o código del fabricante'),
                          const SizedBox(height: 12),
                          _field(_equipmentType, 'Tipo de equipo'),
                          const SizedBox(height: 12),
                          _pair(_field(_imei, 'IMEI'), _field(_serial, 'Número de serie')),
                        ]),
                        const SizedBox(height: 12),
                        _section('Condición de recepción', 'Estado físico y elementos entregados', Icons.inventory_2_outlined, [
                          _field(_condition, 'Condición física al recibir', lines: 3),
                          const SizedBox(height: 12),
                          _field(_accessories, 'Accesorios recibidos', lines: 2),
                        ]),
                      ],
                    ),
                    ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      children: [
                        _section('Servicio solicitado', 'Lo que el cliente pidió al ingresar', Icons.build_outlined, [
                          _field(_service, 'Servicio solicitado', required: true),
                          const SizedBox(height: 12),
                          _field(_failure, 'Falla reportada por el cliente', required: true, lines: 5),
                        ]),
                      ],
                    ),
                    ListView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      children: [
                        _section('Ajuste de importes', 'Corrige mano de obra, refacciones y descuento', Icons.calculate_outlined, [
                          _pair(
                            _field(_labor, 'Mano de obra', number: true, onChanged: (_) => setState(() {})),
                            _field(_parts, 'Refacciones', number: true, onChanged: (_) => setState(() {})),
                          ),
                          const SizedBox(height: 12),
                          _pair(
                            _field(_discount, 'Descuento', number: true, onChanged: (_) => setState(() {})),
                            _field(_paid, 'Anticipo recibido', number: true, onChanged: (_) => setState(() {})),
                          ),
                        ]),
                        const SizedBox(height: 12),
                        _section('Registro del pago', 'El ajuste se reflejará también en caja', Icons.account_balance_wallet_outlined, [
                          DropdownButtonFormField<String>(
                            initialValue: _paymentMethod,
                            decoration: const InputDecoration(labelText: 'Método del ajuste'),
                            items: FinancialRules.paymentMethods.map((method) =>
                              DropdownMenuItem(value: method, child: Text(method))).toList(),
                            onChanged: (value) => setState(() => _paymentMethod = value ?? _paymentMethod),
                          ),
                          const SizedBox(height: 14),
                          _financeSummary(),
                        ]),
                        const SizedBox(height: 12),
                        _section('Garantía del servicio', 'El plazo siempre comienza en la fecha original de registro de la orden.', Icons.verified_user_outlined, [
                          _field(_warrantyDays, 'Días de garantía (0 = sin garantía)', number: true),
                          const SizedBox(height: 7),
                          const Text(
                            'Si modificas este dato después, la fecha de inicio no cambia. El vencimiento se calcula desde el ingreso original.',
                            style: TextStyle(fontSize: 10, color: Color(0xFF81778D)),
                          ),
                        ]),
                      ],
                    ),
                  ]),
                ),
              ),
            ]),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  border: Border(top: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.45))),
                ),
                child: Row(children: [
                  Expanded(child: OutlinedButton(
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  )),
                  const SizedBox(width: 12),
                  Expanded(flex: 2, child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Guardando…' : 'Guardar cambios'),
                  )),
                ]),
              ),
            ),
    ),
  );
}

class OrderDetailSectionPage extends StatelessWidget {
  const OrderDetailSectionPage({super.key, required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    appBar: AppBar(title: Text(title), leading: IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Regresar a la orden', onPressed: () => Navigator.pop(context))),
    body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
  );
}

class OrderEvidenceCameraPage extends StatefulWidget {
  const OrderEvidenceCameraPage({super.key});

  @override
  State<OrderEvidenceCameraPage> createState() => _OrderEvidenceCameraPageState();
}

class _OrderEvidenceCameraPageState extends State<OrderEvidenceCameraPage>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  final List<XFile> _captured = [];
  bool _initializing = false;
  bool _takingPicture = false;
  bool _foreground = true;
  bool _resumeRequested = false;
  String? _error;
  int _cameraIndex = -1;
  FlashMode _flashMode = FlashMode.off;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
  }

  Future<void> _initializeCamera() async {
    if (_initializing || !mounted || !_foreground) return;
    _initializing = true;
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        throw CameraException('NO_CAMERA', 'Este dispositivo no tiene una cámara disponible.');
      }
      if (_cameraIndex < 0 || _cameraIndex >= _cameras.length) {
        _cameraIndex = _cameras.indexWhere(
          (camera) => camera.lensDirection == CameraLensDirection.back,
        );
        if (_cameraIndex < 0) _cameraIndex = 0;
      }
      final controller = CameraController(
        _cameras[_cameraIndex],
        ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      try {
        await controller.setFlashMode(_flashMode);
      } on CameraException {
        // Some front cameras and budget devices do not expose a flash unit.
        _flashMode = FlashMode.off;
      }
      if (!mounted || !_foreground) {
        await controller.dispose();
        return;
      }
      final previous = _controller;
      _controller = controller;
      if (mounted) setState(() => _error = null);
      await previous?.dispose();
    } on CameraException catch (error) {
      if (mounted) setState(() => _error = error.description ?? error.code);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      _initializing = false;
      if (mounted) setState(() {});
      if (_resumeRequested && _foreground && mounted) {
        _resumeRequested = false;
        unawaited(_initializeCamera());
      }
    }
  }

  Future<void> _releaseCamera() async {
    final controller = _controller;
    _controller = null;
    if (mounted) setState(() {});
    await controller?.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_releaseCamera());
    } else if (state == AppLifecycleState.resumed) {
      if (_initializing) {
        _resumeRequested = true;
      } else {
        unawaited(_initializeCamera());
      }
    }
  }

  Future<void> _takePicture() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture ||
        _takingPicture) {
      return;
    }
    setState(() => _takingPicture = true);
    try {
      final image = await controller.takePicture();
      if (mounted) setState(() => _captured.add(image));
    } on CameraException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo tomar la fotografía: ${error.description ?? error.code}')),
        );
      }
    } finally {
      if (mounted) setState(() => _takingPicture = false);
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _initializing || _takingPicture) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    await _releaseCamera();
    await _initializeCamera();
  }

  Future<void> _toggleFlash() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final next = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.always,
      FlashMode.always => FlashMode.torch,
      FlashMode.torch => FlashMode.off,
    };
    try {
      await controller.setFlashMode(next);
      if (mounted) setState(() => _flashMode = next);
    } on CameraException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('El flash no está disponible en esta cámara.')),
        );
      }
    }
  }

  void _finish() {
    if (_captured.isEmpty) return;
    Navigator.of(context).pop(List<XFile>.from(_captured));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Evidencias'),
        leading: IconButton(
          tooltip: 'Cancelar captura',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
        ),
        actions: [
          IconButton(
            tooltip: 'Flash',
            onPressed: _toggleFlash,
            icon: Icon(switch (_flashMode) {
              FlashMode.off => Icons.flash_off,
              FlashMode.auto => Icons.flash_auto,
              FlashMode.always => Icons.flash_on,
              FlashMode.torch => Icons.flashlight_on,
            }),
          ),
          if (_cameras.length > 1)
            IconButton(
              tooltip: 'Cambiar cámara',
              onPressed: _switchCamera,
              icon: const Icon(Icons.cameraswitch_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (controller != null && controller.value.isInitialized)
                  CameraPreview(controller)
                else
                  Center(
                    child: _error == null
                        ? const CircularProgressIndicator(color: Colors.white)
                        : Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.camera_alt_outlined, color: Colors.white70, size: 48),
                                const SizedBox(height: 12),
                                Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                                const SizedBox(height: 12),
                                FilledButton.tonal(
                                  onPressed: _initializeCamera,
                                  child: const Text('Reintentar'),
                                ),
                              ],
                            ),
                          ),
                  ),
                Positioned(
                  left: 16,
                  right: 16,
                  top: 16,
                  child: Row(
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          child: Text(
                            '${_captured.length} ${_captured.length == 1 ? 'foto' : 'fotos'} capturadas',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: const Color(0xFF17131D),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              children: [
                if (_captured.isNotEmpty)
                  SizedBox(
                    height: 66,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _captured.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) => Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: Image.file(
                              File(_captured[index].path),
                              width: 62,
                              height: 62,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            child: InkWell(
                              onTap: () => setState(() => _captured.removeAt(index)),
                              child: const CircleAvatar(
                                radius: 11,
                                backgroundColor: Colors.black87,
                                child: Icon(Icons.close, size: 13, color: Colors.white),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _captured.isEmpty ? null : _finish,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white54),
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        child: Text('Usar ${_captured.length} fotos'),
                      ),
                    ),
                    const SizedBox(width: 18),
                    GestureDetector(
                      onTap: _takingPicture ? null : _takePicture,
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                          color: _takingPicture ? Colors.white38 : const Color(0xFF6C4AB6),
                        ),
                        child: _takingPicture
                            ? const Padding(
                                padding: EdgeInsets.all(20),
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.camera_alt, color: Colors.white, size: 30),
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white70,
                          padding: const EdgeInsets.symmetric(vertical: 15),
                        ),
                        child: const Text('Cancelar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class EvidenceBatchReviewDialog extends StatefulWidget {
  const EvidenceBatchReviewDialog({
    super.key,
    required this.files,
    this.requiredCategory,
  });
  final List<File> files;
  final String? requiredCategory;

  @override
  State<EvidenceBatchReviewDialog> createState() => _EvidenceBatchReviewDialogState();
}

class _EvidenceBatchReviewDialogState extends State<EvidenceBatchReviewDialog> {
  late final List<TextEditingController> _captions;
  String _category = 'DAÑO_PREVIO';

  @override
  void initState() {
    super.initState();
    _category = widget.requiredCategory ?? 'DAÑO_PREVIO';
    _captions = List.generate(widget.files.length, (_) => TextEditingController());
  }

  @override
  void dispose() {
    for (final controller in _captions) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final multiple = widget.files.length > 1;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                multiple ? 'Describir evidencias (${widget.files.length})' : 'Descripción de evidencia',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                multiple
                    ? 'Agrega una descripción a cada fotografía antes de guardarlas.'
                    : 'Describe lo que muestra esta fotografía.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Tipo de evidencia'),
                onChanged: widget.requiredCategory == null
                    ? (value) => setState(() => _category = value ?? _category)
                    : null,
                items: const [
                  DropdownMenuItem(value: 'RECEPCION', child: Text('Recepción del equipo')),
                  DropdownMenuItem(value: 'DAÑO_PREVIO', child: Text('Daño previo al ingreso')),
                  DropdownMenuItem(value: 'DIAGNOSTICO', child: Text('Hallazgos del diagnóstico')),
                  DropdownMenuItem(value: 'HALLAZGO_ADICIONAL', child: Text('Falla adicional encontrada')),
                  DropdownMenuItem(value: 'PROCESO', child: Text('Proceso de reparación')),
                  DropdownMenuItem(value: 'ENTREGA', child: Text('Condición al entregar')),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: widget.files.length,
                  separatorBuilder: (_, _) => const Divider(height: 22),
                  itemBuilder: (context, index) => Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.file(
                          widget.files[index],
                          width: 76,
                          height: 76,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _captions[index],
                          maxLines: 2,
                          decoration: InputDecoration(
                            labelText: multiple ? 'Descripción ${index + 1}' : 'Descripción',
                            hintText: 'Ej. Estado al recibir, daño, reparación',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancelar'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop({
                      'captions': _captions.map((controller) => controller.text.trim()).toList(),
                      'category': _category,
                    }),
                    child: Text(multiple ? 'Guardar todas' : 'Guardar foto'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

 
class EvidenceExportPage extends StatefulWidget {
  const EvidenceExportPage({
    super.key,
    required this.file,
    required this.suggestedName,
  });

  final File file;
  final String suggestedName;

  @override
  State<EvidenceExportPage> createState() => _EvidenceExportPageState();
}

class _EvidenceExportPageState extends State<EvidenceExportPage> {
  late final TextEditingController _fileName;

  @override
  void initState() {
    super.initState();
    _fileName = TextEditingController(text: widget.suggestedName);
  }

  @override
  void dispose() {
    _fileName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    appBar: AppBar(title: const Text('Exportar evidencia')),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Container(
          height: 320,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.file(widget.file, fit: BoxFit.contain),
        ),
        const SizedBox(height: 18),
        const SectionHeading('Guardar una copia'),
        const SizedBox(height: 8),
        const Text(
          'La fotografía original seguirá vinculada a la orden. Esta acción crea una copia en la ubicación que selecciones.',
          style: TextStyle(fontSize: 12, color: Color(0xFF81778D)),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _fileName,
          decoration: const InputDecoration(
            labelText: 'Nombre del archivo',
            prefixIcon: Icon(Icons.drive_file_rename_outline),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: () {
            final name = _fileName.text.trim();
            if (name.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Escribe un nombre para el archivo.')),
              );
              return;
            }
            Navigator.of(context).pop(name);
          },
          icon: const Icon(Icons.save_alt),
          label: const Text('Elegir ubicación y guardar'),
        ),
      ],
    ),
  );
}


class OrderSettlementPage extends StatefulWidget {
  const OrderSettlementPage({super.key, required this.store, required this.order, required this.onSettled});
  final LocalStore store;
  final Map<String, Object?> order;
  final VoidCallback onSettled;
  @override
  State<OrderSettlementPage> createState() => _OrderSettlementPageState();
}

class _OrderSettlementPageState extends State<OrderSettlementPage> {
  final _received = TextEditingController();
  final _rate = TextEditingController();
  final _reference = TextEditingController();
  String _method = 'EFECTIVO';
  String _currency = 'MXN';
  bool _acceptUsd = false;
  bool _saving = false;
  bool _settled = false;
  bool _printBusy = false;
  bool _shareBusy = false;
  int _presetWarrantyDays = 0;
  String _presetWarrantyName = '';
  String _presetWarrantyCoverage = '';
  String _presetWarrantyClaimProcess = '';
  String _presetWarrantyResolution = '';
  String _presetWarrantyConditions = '';
  Map<String, Object?>? _settledOrder;

  double get _total => _num(widget.order['total']);
  double get _paid => _num(widget.order['paid']);
  double get _remaining => FinancialRules.money((_total - _paid).clamp(0.0, double.infinity).toDouble());
  double _number(String value) => double.tryParse(value.trim().replaceAll(',', '.')) ?? 0;
  double get _exchangeRate => _number(_rate.text);
  double get _receivedInMxn => _currency == 'USD' ? _number(_received.text) * _exchangeRate : _number(_received.text);
  bool get _isPresetWarranty => _presetWarrantyDays > 0;
  int get _finalWarrantyDays => _presetWarrantyDays;
  String get _finalWarrantyTerms => _presetWarrantyConditions;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadMaterials();
  }

  @override
  void dispose() {
    _received.dispose();
    _rate.dispose();
    _reference.dispose();
    _inventorySearch.dispose();
    _inventoryQuantity.dispose();
    _externalDescription.dispose();
    _externalQuantity.dispose();
    _externalPrice.dispose();
    _externalSupplierName.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final values = await Future.wait([
        widget.store.setting('pos.usd_exchange_rate', fallback: ''),
        widget.store.setting('pos.accept_usd_cash', fallback: '0'),
      ]);
      if (!mounted) return;
      setState(() {
        _rate.text = values[0];
        _acceptUsd = values[1] == '1';
        // The service's selected warranty is snapshotted when the order is created.
        // Editing the workshop catalog later must not rewrite an existing order.
        _presetWarrantyDays = _num(widget.order['warranty_days']).round();
        _presetWarrantyName = _str(widget.order['warranty_type_name']);
        _presetWarrantyCoverage = _str(widget.order['warranty_coverage']);
        _presetWarrantyClaimProcess = _str(widget.order['warranty_claim_process']);
        _presetWarrantyResolution = _str(widget.order['warranty_resolution']);
        _presetWarrantyConditions = _str(widget.order['warranty_conditions'], _str(widget.order['warranty_terms']));
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _presetWarrantyDays = _num(widget.order['warranty_days']).round();
          _presetWarrantyName = _str(widget.order['warranty_type_name']);
          _presetWarrantyCoverage = _str(widget.order['warranty_coverage']);
          _presetWarrantyClaimProcess = _str(widget.order['warranty_claim_process']);
          _presetWarrantyResolution = _str(widget.order['warranty_resolution']);
          _presetWarrantyConditions = _str(widget.order['warranty_conditions'], _str(widget.order['warranty_terms']));
        });
      }
    }
  }

  bool _inventoryEnabled = false;
  bool _externalEnabled = false;
  List<Map<String, Object?>> _inventoryParts = [];
  List<Map<String, Object?>> _externalParts = [];
  List<Map<String, Object?>> _supplierOptions = [];
  List<Map<String, Object?>> _inventoryCatalog = [];
  final _inventorySearch = TextEditingController();
  final _inventoryQuantity = TextEditingController(text: '1');
  final _externalDescription = TextEditingController();
  final _externalQuantity = TextEditingController(text: '1');
  final _externalPrice = TextEditingController();
  final _externalSupplierName = TextEditingController();
  int? _externalSupplierId;

  Future<void> _loadMaterials() async {
    try {
      final values = await Future.wait([
        widget.store.orderParts(widget.order['id'] as int),
        widget.store.orderExternalParts(widget.order['id'] as int),
        widget.store.orderPartSupplierOptions(),
        widget.store.inventory(),
      ]);
      if (!mounted) return;
      final inventory = values[0];
      final external = values[1];
      setState(() {
        _inventoryParts = inventory;
        _externalParts = external;
        _supplierOptions = values[2];
        _inventoryCatalog = values[3]
            .where((item) => _num(item['stock']) > 0).toList();
        _inventoryEnabled = _inventoryEnabled || inventory.isNotEmpty;
        _externalEnabled = _externalEnabled || external.isNotEmpty;
      });
    } catch (_) {
    }
  }

  List<Map<String, Object?>> get _matchingInventory {
    final query = _inventorySearch.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    final compact = query.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
    return _inventoryCatalog.where((item) {
      final name = _str(item['name']).toLowerCase();
      final sku = _str(item['sku']).toLowerCase();
      final barcode = _str(item['barcode']).toLowerCase();
      final normalizedSku = sku.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
      final normalizedBarcode = barcode.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
      return name.contains(query) || sku.toLowerCase().contains(query) ||
          barcode.toLowerCase().contains(query) ||
          (compact.isNotEmpty && (normalizedSku.contains(compact) || normalizedBarcode.contains(compact)));
    }).take(12).toList();
  }

  Future<void> _addInventoryItem(Map<String, Object?> item) async {
    try {
      final quantity = double.tryParse(_inventoryQuantity.text.trim().replaceAll(',', '.')) ?? 1;
      if (!quantity.isFinite || quantity <= 0) throw ArgumentError('Indica una cantidad válida.');
      await widget.store.addOrderPart(widget.order['id'] as int, item['id'] as int, quantity);
      if (!mounted) return;
      _inventorySearch.clear();
      _inventoryQuantity.text = '1';
      await _loadMaterials();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${_str(item['name'])} agregado y descontado del inventario.')),
        );
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _scanInventoryPart() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const BarcodeScannerPage()),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    final item = await widget.store.inventoryItemByCode(code.trim());
    if (!mounted) return;
    if (item == null || _num(item['stock']) <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se encontró la pieza o no tiene existencias.')));
      return;
    }
    await _addInventoryItem(item);
  }

  Future<void> _addExternalPart() async {
    final qty = double.tryParse(_externalQuantity.text.trim().replaceAll(',', '.'));
    final amount = double.tryParse(_externalPrice.text.trim().replaceAll(',', '.'));
    if (_externalDescription.text.trim().isEmpty || qty == null || amount == null ||
        !qty.isFinite || !amount.isFinite || qty <= 0 || amount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Completa pieza, cantidad e importe válidos.')));
      return;
    }
    try {
      await widget.store.addExternalOrderPart(widget.order['id'] as int,
        description: _externalDescription.text, quantity: qty, unitPrice: amount,
        supplierId: _externalSupplierId, supplierName: _externalSupplierName.text);
      _externalDescription.clear();
      _externalQuantity.text = '1';
      _externalPrice.clear();
      _externalSupplierName.clear();
      await _loadMaterials();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pieza externa agregada al servicio.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _createSupplierInline() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SupplierFormPage(store: widget.store)),
    );
    if (created != true || !mounted) return;
    final refreshed = await widget.store.orderPartSupplierOptions();
    if (!mounted) return;
    setState(() {
      _supplierOptions = refreshed;
      if (refreshed.isNotEmpty) _externalSupplierId = refreshed.last['id'] as int;
    });
  }

  Future<void> _complete({required bool printTicket}) async {
    if (_saving || _settled) return;
    if (_remaining > 0.01) {
      if (_method == 'EFECTIVO') {
        if (_currency == 'USD' && (_exchangeRate <= 0 || ! _exchangeRate.isFinite)) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Indica un tipo de cambio válido.')));
          return;
        }
        if (_number(_received.text) <= 0 || _receivedInMxn + 0.01 < _remaining) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('El efectivo recibido no cubre el saldo pendiente.')));
          return;
        }
      }
      if (_method == 'TRANSFERENCIA' && _reference.text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Captura la referencia de la transferencia.')));
        return;
      }
    }
    setState(() => _saving = true);
    try {
      String reference = _reference.text.trim();
      String note = '';
      if (_method == 'EFECTIVO') {
        if (_currency == 'USD') {
          reference = 'USD ${_number(_received.text).toStringAsFixed(2)} · TC ${_exchangeRate.toStringAsFixed(2)}';
          note = 'Recibido USD ${_number(_received.text).toStringAsFixed(2)} · Tipo de cambio ${_exchangeRate.toStringAsFixed(2)} · Equivalente ${_money(_receivedInMxn)} · Cambio ${_money(_receivedInMxn - _remaining)}';
        } else {
          note = 'Efectivo recibido ${_money(_number(_received.text))} · Cambio ${_money(_number(_received.text) - _remaining)}';
        }
      } else if (_method == 'TRANSFERENCIA') {
        note = 'Referencia de transferencia: $reference';
      } else if (_method == 'TARJETA') {
        note = reference.isEmpty ? 'Pago con tarjeta' : 'Referencia de tarjeta: $reference';
      }
      if (_remaining > 0.01) {
        await widget.store.addOrderPayment(
          widget.order['id'] as int,
          _remaining,
          _method,
          reference: reference,
          notes: note,
          paymentBreakdown: [{'method': _method, 'amount': _remaining}],
        );
      }
      await widget.store.activateOrderWarranty(
        widget.order['id'] as int,
        days: _finalWarrantyDays,
        terms: _finalWarrantyTerms,
        typeId: _str(widget.order['warranty_type_id']),
        typeName: _presetWarrantyName,
        coverage: _presetWarrantyCoverage,
        claimProcess: _presetWarrantyClaimProcess,
        resolution: _presetWarrantyResolution,
        conditions: _presetWarrantyConditions,
      );
      // In the workshop's normal flow, payment is when the technician hands
      // the repaired device back to the customer. Close delivery automatically.
      await widget.store.setOrderStatus(
        widget.order['id'] as int,
        'ENTREGADO',
        note: 'Servicio liquidado, garantía registrada y equipo entregado al cliente.',
      );
      final refreshed = await widget.store.order(widget.order['id'] as int);
      if (!mounted) return;
      setState(() { _settled = true; _settledOrder = refreshed ?? widget.order; _saving = false; });
      widget.onSettled();
      if (printTicket) await _printTicket();
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo finalizar la liquidación: $error')));
      }
    }
  }

  Future<Uint8List> _ticketPdf() async {
    final order = _settledOrder ?? widget.order;
    final business = await _ticketBusinessInfo(widget.store);
    final ticketHeading = await widget.store.setting('print.ticket_heading', fallback: 'COMPROBANTE DE SERVICIO');
    final ticketFooter = await widget.store.setting('print.footer', fallback: 'Gracias por confiar en nuestro taller.');
    final serviceFormat = await widget.store.setting('print.service_format', fallback: 'thermal');
    final warrantyStart = DateTime.tryParse(_str(order['warranty_starts_at']))?.toLocal() ?? DateTime.now();
    final warrantyEnd = DateTime.tryParse(_str(order['warranty_ends_at']))?.toLocal() ?? (_finalWarrantyDays > 0 ? warrantyStart.add(Duration(days: _finalWarrantyDays)) : null);
    final warrantyCharacters = _presetWarrantyCoverage.length +
        _presetWarrantyClaimProcess.length +
        _presetWarrantyResolution.length +
        _presetWarrantyConditions.length;
    final ticketHeightMm = (205.0 + (warrantyCharacters / 40).ceil() * 4.2)
        .clamp(220.0, 650.0).toDouble();
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: serviceFormat == 'half_letter_landscape'
          ? const PdfPageFormat(215.9 * PdfPageFormat.mm, 139.7 * PdfPageFormat.mm)
          : PdfPageFormat(80 * PdfPageFormat.mm, ticketHeightMm * PdfPageFormat.mm),
      margin: const pw.EdgeInsets.all(12),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        ..._ticketBusinessHeader(business),
        pw.Center(child: pw.Text(ticketHeading, style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold))),
        pw.SizedBox(height: 7),
        pw.Divider(),
        pw.Text('Folio: ${_str(order['folio'])}'),
        pw.Text('Fecha: ${_date(DateTime.now().toIso8601String())}'),
        pw.Text('Cliente: ${_str(order['client_name'])}'),
        pw.Text('Equipo: ${_str(order['brand'])} ${_str(order['model'])}'),
        pw.Text('IMEI/Serie: ${_str(order['imei']).isEmpty ? _str(order['serial'], 'No registrado') : _str(order['imei'])}'),
        pw.Divider(),
        pw.Text('Servicio: ${_str(order['service_name'])}'),
        pw.Divider(),
        pw.Text('TOTAL: ${_money(order['total'])}', style: const pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        if (_num(order['total']) > 0 && _num(order['paid']) >= _num(order['total']))
          pw.Text('PAGADO EN SU TOTALIDAD', style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold))
        else
          pw.Text('ANTICIPO RECIBIDO: ${_money(order['paid'])}', style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        pw.Divider(),
        pw.Text(_finalWarrantyDays > 0 ? 'GARANTÍA APLICADA: ${_presetWarrantyName.isEmpty ? 'Garantía del local' : _presetWarrantyName} · $_finalWarrantyDays días' : 'SERVICIO SIN GARANTÍA', style: const pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        if (_finalWarrantyDays > 0) ...[
          pw.Text('Inicio: ${_date(warrantyStart.toIso8601String())}'),
          pw.Text('Vence: ${_date(warrantyEnd!.toIso8601String())}'),
          if (_presetWarrantyCoverage.isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Text('QUÉ CUBRE', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(_presetWarrantyCoverage, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (_presetWarrantyClaimProcess.isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Text('CÓMO HACERLA VÁLIDA', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(_presetWarrantyClaimProcess, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (_presetWarrantyResolution.isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Text('SOLUCIÓN APLICABLE', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(_presetWarrantyResolution, style: const pw.TextStyle(fontSize: 8)),
          ],
          if (_presetWarrantyConditions.isNotEmpty) ...[
            pw.SizedBox(height: 5),
            pw.Text('CONDICIONES Y EXCLUSIONES', style: const pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text(_presetWarrantyConditions, style: const pw.TextStyle(fontSize: 8)),
          ],
        ] else
          pw.Text('Este servicio no cuenta con cobertura de garantía.', style: const pw.TextStyle(fontSize: 8)),
        pw.Divider(),
        pw.Center(child: pw.Text(ticketFooter, style: const pw.TextStyle(fontSize: 8))),
      ]),
    ));
    return doc.save();
  }

  Future<void> _printTicket() async {
    if (_printBusy) return;
    setState(() => _printBusy = true);
    try {
      final bytes = await _ticketPdf();
      await ExternalActivitySessionGuard.run(() => _printForDestination(widget.store,
        destination: 'service',
        onLayout: (_) async => bytes,
        name: 'eShokFix-${_str(widget.order['folio'])}-garantia.pdf',
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('El cobro quedó registrado, pero no se pudo imprimir: $error')));
    } finally {
      if (mounted) setState(() => _printBusy = false);
    }
  }

  Future<void> _shareWhatsAppTicket() async {
    if (_shareBusy) return;
    setState(() => _shareBusy = true);
    try {
      final bytes = await _ticketPdf();
      PdfRaster? raster;
      await for (final page in Printing.raster(bytes, pages: const [0], dpi: 180)) { raster = page; break; }
      if (raster == null) throw StateError('No se pudo generar la imagen del ticket.');
      final png = await raster.toPng();
      final directory = await getTemporaryDirectory();
      final file = File('${directory.path}/ticket-${_str(widget.order['folio'])}.png');
      await file.writeAsBytes(png, flush: true);
      final client = _str(widget.order['client_name'], 'cliente');
      final message = 'Hola $client. Te compartimos tu comprobante de servicio y las condiciones de garantía. ¡Gracias por confiar en nuestro taller!';
      await ExternalActivitySessionGuard.run(() => SharePlus.instance.share(ShareParams(
        files: [XFile(file.path)],
        text: message,
        subject: 'Comprobante y garantía ${_str(widget.order['folio'])}',
      )));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo compartir el ticket: $error')));
    } finally {
      if (mounted) setState(() => _shareBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final due = _remaining;
    final preset = _isPresetWarranty;
    final messenger = ScaffoldMessenger.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Liquidar servicio')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Folio ${_str(widget.order['folio'])}', style: const TextStyle(color: eShokPurple, fontWeight: FontWeight.w900)),
          const SizedBox(height: 5),
          Text(_str(widget.order['client_name']), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          Text('${_str(widget.order['brand'])} ${_str(widget.order['model'])} · ${_str(widget.order['service_name'])}', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const Divider(height: 20),
          _settlementLine('Total del servicio', _money(_total)),
          _settlementLine('Anticipos registrados', _money(_paid)),
          _settlementLine('Saldo a liquidar', _money(due), strong: true),
        ])),
        const SizedBox(height: 14),
        const SizedBox(height: 14),
        const SectionHeading('Refacciones y materiales', subtitle: 'Agrega lo utilizado directamente aquí, antes de cobrar'),
        const SizedBox(height: 8),
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _inventoryEnabled,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Piezas de inventario', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text('Busca por nombre, SKU o código de barras', style: TextStyle(fontSize: 11)),
            onChanged: _settled || _saving ? null : (value) => setState(() {
              _inventoryEnabled = value == true;
            }),
          ),
          if (_inventoryEnabled) ...[
            Row(children: [
              Expanded(child: TextField(
                controller: _inventorySearch,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Nombre, SKU o código de barras',
                  isDense: true,
                ),
              )),
              const SizedBox(width: 7),
              IconButton.filledTonal(
                tooltip: 'Escanear con cámara',
                onPressed: _settled || _saving ? null : _scanInventoryPart,
                icon: const Icon(Icons.qr_code_scanner),
              ),
            ]),
            const SizedBox(height: 5),
            SizedBox(width: 120, child: TextField(
              controller: _inventoryQuantity,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Cantidad', isDense: true),
            )),
            ..._matchingInventory.map((item) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(_str(item['name']), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('SKU: ${_str(item['sku'], 'Sin SKU')} · Stock: ${_num(item['stock']).toStringAsFixed(2)}'),
              trailing: IconButton(
                tooltip: 'Agregar pieza',
                onPressed: _settled || _saving ? null : () => _addInventoryItem(item),
                icon: const Icon(Icons.add_circle, color: eShokPurple),
              ),
            )),
            if (_matchingInventory.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No hay coincidencias con existencias disponibles.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D)))),
            if (_inventoryParts.isNotEmpty) ...[
              const Divider(),
              ..._inventoryParts.map((part) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${_str(part['description'])} × ${_num(part['quantity']).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Inventario descontado · sin cargo duplicado', style: TextStyle(fontSize: 10)),
                trailing: IconButton(
                  tooltip: 'Quitar pieza de la orden',
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFB65E69)),
                  onPressed: _settled || _saving ? null : () async {
                    try { await widget.store.removeOrderPart(widget.order['id'] as int, part['id'] as int); await _loadMaterials(); }
                    catch (error) { if (mounted) messenger.showSnackBar(SnackBar(content: Text('$error'))); }
                  },
                ),
              )),
            ],
          ],
          const Divider(height: 18),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _externalEnabled,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Piezas externas', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text('Registra materiales comprados fuera del inventario', style: TextStyle(fontSize: 11)),
            onChanged: _settled || _saving ? null : (value) => setState(() {
              _externalEnabled = value == true;
            }),
          ),
          if (_externalEnabled) ...[
            TextField(controller: _externalDescription, decoration: const InputDecoration(labelText: 'Pieza o material')),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: _externalQuantity, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Cantidad'))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: _externalPrice, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Precio al cliente'))),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: DropdownButtonFormField<int?>(
                initialValue: _supplierOptions.any((row) => row['id'] == _externalSupplierId) ? _externalSupplierId : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Proveedor'),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('Sin seleccionar')),
                  ..._supplierOptions.map((row) => DropdownMenuItem<int?>(value: row['id'] as int, child: Text(_str(row['name']), overflow: TextOverflow.ellipsis))),
                ],
                onChanged: _settled || _saving ? null : (value) => setState(() => _externalSupplierId = value),
              )),
              const SizedBox(width: 7),
              IconButton.filledTonal(
                tooltip: 'Registrar proveedor',
                onPressed: _settled || _saving ? null : _createSupplierInline,
                icon: const Icon(Icons.add),
              ),
            ]),
            if (_externalSupplierId == null) ...[
              const SizedBox(height: 7),
              TextField(controller: _externalSupplierName, decoration: const InputDecoration(labelText: 'Nombre del proveedor (opcional)')),
            ],
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: _settled || _saving ? null : _addExternalPart,
              icon: const Icon(Icons.add),
              label: const Text('Agregar pieza externa'),
            )),
            if (_externalParts.isNotEmpty) ...[
              const Divider(),
              ..._externalParts.map((part) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text('${_str(part['description'])} × ${_num(part['quantity']).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${_str(part['supplier_name'], 'Sin proveedor')} · ${_money(part['line_total'])}', style: const TextStyle(fontSize: 10)),
                trailing: IconButton(
                  tooltip: 'Quitar pieza externa',
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFB65E69)),
                  onPressed: _settled || _saving ? null : () async {
                    try { await widget.store.removeExternalOrderPart(widget.order['id'] as int, part['id'] as int); await _loadMaterials(); }
                    catch (error) { if (mounted) messenger.showSnackBar(SnackBar(content: Text('$error'))); }
                  },
                ),
              )),
            ],
          ],
        ])),
        const SizedBox(height: 14),
        if (!_settled && due > 0.01) ...[
          const SectionHeading('Forma de pago', subtitle: 'Se liquida el saldo completo, igual que en el POS.'),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'EFECTIVO', label: Text('Efectivo'), icon: Icon(Icons.payments_outlined)),
              ButtonSegment(value: 'TRANSFERENCIA', label: Text('Transferencia'), icon: Icon(Icons.account_balance_outlined)),
              ButtonSegment(value: 'TARJETA', label: Text('Tarjeta'), icon: Icon(Icons.credit_card_outlined)),
            ],
            selected: {_method},
            onSelectionChanged: (v) => setState(() { _method = v.first; _received.clear(); _reference.clear(); }),
          ),
          if (_method == 'EFECTIVO') ...[
            const SizedBox(height: 10),
            const Text('Moneda', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
            const SizedBox(height: 7),
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(value: 'MXN', label: Text('Pesos MXN')),
                    if (_acceptUsd) const ButtonSegment(value: 'USD', label: Text('Dólares USD')),
                  ],
                  selected: {_acceptUsd ? _currency : 'MXN'},
                  onSelectionChanged: (v) => setState(() { _currency = v.first; _received.clear(); }),
                ),
              ),
            ),
            if (_currency == 'USD') ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: TextField(
                    controller: _rate,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Tipo de cambio (MXN por USD)'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: _settlementMoneyHighlight('Anticipo', _money(_paid), color: const Color(0xFF6F647E))),
              const SizedBox(width: 9),
              Expanded(child: _settlementMoneyHighlight('Faltante', _money(due), color: eShokPurple, prominent: true)),
            ]),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: GlassCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_currency == 'USD' ? 'Dólares' : 'Efectivo',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 7),
                      TextField(
                        controller: _received,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
                        decoration: InputDecoration(
                          prefixText: _currency == 'USD' ? r'US$ ' : r'$ ',
                          hintText: '0.00',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (_currency == 'USD') Expanded(child: GlassCard(
                  padding: const EdgeInsets.all(13),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Equivalente en MXN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 5),
                    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                      child: Text(_money(_receivedInMxn), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: eShokPurple))),
                  ]),
                )),
                if (_currency == 'USD') const SizedBox(width: 8),
                Expanded(child: GlassCard(
                  padding: const EdgeInsets.all(13),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Cambio', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 7),
                    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                      child: Text(_money((_receivedInMxn - due).clamp(0.0, double.infinity).toDouble()),
                        style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: eShokPurple))),
                  ]),
                )),
              ],
            ),
          ],
          if (_method == 'TRANSFERENCIA' || _method == 'TARJETA') ...[
            const SizedBox(height: 10),
            TextField(controller: _reference, decoration: InputDecoration(labelText: _method == 'TRANSFERENCIA' ? 'Referencia de transferencia' : 'Referencia de tarjeta (opcional)')),
          ],
        ],
        const SizedBox(height: 14),
        const SectionHeading('Garantía del servicio'),
        const SizedBox(height: 8),
        GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (preset) ...[
            Row(children: [
              const Icon(Icons.verified_outlined, color: Color(0xFF258A62)),
              const SizedBox(width: 8),
              Expanded(child: Text('${_presetWarrantyName.isEmpty ? 'Garantía registrada' : _presetWarrantyName} · $_presetWarrantyDays días', style: const TextStyle(fontWeight: FontWeight.w900))),
            ]),
            const SizedBox(height: 8),
            if (_presetWarrantyCoverage.isNotEmpty) Text('Cubre: $_presetWarrantyCoverage', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (_presetWarrantyClaimProcess.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text('Para hacerla válida: $_presetWarrantyClaimProcess', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
            if (_presetWarrantyResolution.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text('Solución: $_presetWarrantyResolution', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
            if (_presetWarrantyConditions.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text('Condiciones: $_presetWarrantyConditions', style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ],
          ] else
            const Text('Este servicio fue configurado sin garantía. No se asignará cobertura al liquidarlo.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
        ])),
        const SizedBox(height: 16),
        if (!_settled) ...[
          SizedBox(width: double.infinity, child: OutlinedButton.icon(
            onPressed: _saving ? null : () => _complete(printTicket: false),
            icon: const Icon(Icons.check_circle_outline),
            label: Text(_saving ? 'Procesando…' : 'COBRAR SIN TICKET'),
          )),
          const SizedBox(height: 9),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: _saving ? null : () => _complete(printTicket: true),
            icon: const Icon(Icons.print_outlined),
            label: const Text('COBRAR CON TICKET'),
          )),
        ] else ...[
          const GlassCard(child: Row(children: [Icon(Icons.check_circle, color: Color(0xFF258A62)), SizedBox(width: 9), Expanded(child: Text('Liquidación registrada y garantía activada.', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF258A62))))])),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: OutlinedButton.icon(onPressed: _printBusy ? null : _printTicket, icon: const Icon(Icons.print_outlined), label: Text(_printBusy ? 'Preparando ticket…' : 'Imprimir ticket'))),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: _shareBusy ? null : _shareWhatsAppTicket,
            icon: const Icon(Icons.chat_outlined),
            label: Text(_shareBusy ? 'Preparando imagen…' : 'Compartir ticket como imagen'),
          )),
          const SizedBox(height: 8),
          TextButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back), label: const Text('Cerrar liquidación')),
        ],
      ])),
    );
  }
}

Widget _settlementMoneyHighlight(String label, String value, {required Color color, bool prominent = false}) => GlassCard(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
    const SizedBox(height: 5),
    FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
      child: Text(value, style: TextStyle(fontSize: prominent ? 24 : 20, fontWeight: FontWeight.w900, color: color))),
  ]),
);

Widget _settlementLine(String label, String value, {bool strong = false}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(children: [
    Expanded(child: Text(label, style: TextStyle(fontSize: 11, fontWeight: strong ? FontWeight.w900 : FontWeight.w600))),
    Text(value, style: TextStyle(fontSize: strong ? 17 : 12, fontWeight: FontWeight.w900, color: strong ? eShokPurple : eShokInk)),
  ]),
);

class _WarrantyFireflies extends StatefulWidget {
  const _WarrantyFireflies({required this.color});
  final Color color;

  @override
  State<_WarrantyFireflies> createState() => _WarrantyFirefliesState();
}

class _WarrantyFirefliesState extends State<_WarrantyFireflies>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) => CustomPaint(
      painter: _WarrantyFireflyPainter(_controller.value, widget.color),
      size: Size.infinite,
    ),
  );
}

class _WarrantyFireflyPainter extends CustomPainter {
  const _WarrantyFireflyPainter(this.progress, this.color);
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    const seeds = <List<double>>[
      [0.12, 0.24, 0.00], [0.31, 0.72, 0.19], [0.56, 0.18, 0.37],
      [0.78, 0.63, 0.54], [0.91, 0.28, 0.71], [0.43, 0.88, 0.83],
      [0.68, 0.43, 0.11], [0.20, 0.52, 0.63],
      [0.08, 0.78, 0.31], [0.37, 0.34, 0.47], [0.84, 0.84, 0.76],
      [0.53, 0.56, 0.91], [0.72, 0.12, 0.25], [0.27, 0.13, 0.59],
    ];
    for (final seed in seeds) {
      final phase = (progress + seed[2]) % 1.0;
      final pulse = (0.5 + 0.5 * math.sin(phase * math.pi * 2)).clamp(0.0, 1.0).toDouble();
      final drift = math.sin((phase + seed[2]) * math.pi * 2) * 5;
      final point = Offset(size.width * seed[0] + drift, size.height * seed[1]);
      final opacity = 0.22 + pulse * 0.58;
      canvas.drawCircle(point, 2.8 + pulse * 2.0, Paint()
        ..color = color.withValues(alpha: opacity)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
      canvas.drawCircle(point, 1.25, Paint()
        ..color = Color.lerp(color, Colors.white, .48)!.withValues(alpha: opacity + 0.12));
    }
  }

  @override
  bool shouldRepaint(covariant _WarrantyFireflyPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}



class _DiagnosticReportPage extends StatefulWidget {
  const _DiagnosticReportPage({
    required this.services,
    required this.findings,
    required this.recommendation,
    required this.labor,
    required this.parts,
    required this.discount,
  });

  final List<Map<String, Object?>> services;
  final TextEditingController findings;
  final TextEditingController recommendation;
  final TextEditingController labor;
  final TextEditingController parts;
  final TextEditingController discount;

  @override
  State<_DiagnosticReportPage> createState() => _DiagnosticReportPageState();
}

class _DiagnosticReportPageState extends State<_DiagnosticReportPage> {
  bool _repairable = true;
  bool _discountEnabled = false;
  bool _discountIsPercent = false;
  late String _selectedService = _str(widget.services.first['name']);

  double get _repairCost => _num(widget.labor.text);
  double get _discountInput => _num(widget.discount.text);
  double get _discountAmount => !_discountEnabled ? 0 : FinancialRules.money(
      _discountIsPercent
          ? _repairCost * (_discountInput.clamp(0, 100) / 100)
          : _discountInput.clamp(0, _repairCost));
  double get _quoteTotal => FinancialRules.money((_repairCost - _discountAmount).clamp(0, double.infinity));

  Map<String, Object?> _result() => {
    'repairable': _repairable,
    'findings': widget.findings.text,
    'recommendation': widget.recommendation.text,
    'service': _selectedService,
    'labor': _repairCost,
    'parts': 0.0,
    'discount': _discountAmount,
    'discount_enabled': _discountEnabled,
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      centerTitle: true,
      title: const Text('Resultado del diagnóstico'),
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
        children: [
          const Text(
            'Registra lo encontrado y prepara el mensaje para el cliente.',
            style: TextStyle(fontSize: 13, color: Color(0xFF81778D)),
          ),
          const SizedBox(height: 18),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Tiene reparación'), icon: Icon(Icons.build_outlined)),
              ButtonSegment(value: false, label: Text('No reparable'), icon: Icon(Icons.block_outlined)),
            ],
            selected: {_repairable},
            onSelectionChanged: (value) => setState(() => _repairable = value.first),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: widget.findings,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Falla(s) encontrada(s)',
              hintText: 'Describe cada desperfecto detectado',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: widget.recommendation,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: _repairable ? 'Reparación recomendada' : 'Motivo por el que no es reparable',
              hintText: _repairable ? 'Qué trabajo se propone realizar' : 'Explica por qué no conviene o no es posible repararlo',
              alignLabelWithHint: true,
            ),
          ),
          if (_repairable) ...[
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _selectedService,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Servicio propuesto'),
              items: widget.services.map((service) => DropdownMenuItem(
                value: _str(service['name']),
                child: Text(_str(service['name'])),
              )).toList(),
              onChanged: (value) {
                if (value == null) return;
                setState(() => _selectedService = value);
              },
            ),
            const SizedBox(height: 14),
            TextField(
              controller: widget.labor,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Costo de la reparación total',
                hintText: 'Incluye mano de obra y refacciones',
                prefixText: r'$ ',
              ),
            ),
            const SizedBox(height: 12),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Aplicar descuento', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: const Text('Si está desactivado, no aparecerá en el mensaje al cliente.'),
              value: _discountEnabled,
              activeThumbColor: eShokPurple,
              onChanged: (value) => setState(() => _discountEnabled = value),
            ),
            if (_discountEnabled) ...[
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Monto fijo'), icon: Icon(Icons.attach_money)),
                  ButtonSegment(value: true, label: Text('Porcentaje'), icon: Icon(Icons.percent)),
                ],
                selected: {_discountIsPercent},
                onSelectionChanged: (value) => setState(() => _discountIsPercent = value.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: widget.discount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: _discountIsPercent ? 'Porcentaje de descuento' : 'Monto del descuento',
                  suffixText: _discountIsPercent ? '%' : null,
                  prefixText: _discountIsPercent ? null : r'$ ',
                ),
              ),
              const SizedBox(height: 6),
              Text('Descuento aplicado: ${_money(_discountAmount)}',
                style: const TextStyle(fontSize: 12, color: eShokPurple, fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                color: eShokPurpleLight.withValues(alpha: .22),
                borderRadius: BorderRadius.circular(17),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Total de cotización', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  Text(_money(_quoteTotal),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: eShokPurple)),
                ],
              ),
            ),
          ] else
            Container(
              margin: const EdgeInsets.only(top: 16),
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: const Color(0xFFF4EFFB),
                borderRadius: BorderRadius.circular(15),
              ),
              child: const Text(
                'La orden pasará a LISTO para que el cliente pueda recoger el equipo. No se generará una reparación ni un cobro.',
                style: TextStyle(fontSize: 12, color: Color(0xFF716780), height: 1.45),
              ),
            ),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Row(
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, _result()),
                icon: const Icon(Icons.send_rounded),
                label: Text(_repairable ? 'Enviar diagnóstico y cotización' : 'Notificar y solicitar recogida'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                  backgroundColor: eShokPurple,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}


class _UnrepairableDeliveryPageState extends State<UnrepairableDeliveryPage> {
  bool _loading = true, _saving = false, _chargeEnabled = false;
  double _charge = 0;
  String _method = 'EFECTIVO';
  final TextEditingController _paymentReference = TextEditingController();

  @override
  void dispose() {
    _paymentReference.dispose();
    super.dispose();
  }

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    _chargeEnabled = await widget.store.setting('orders.unrepairable_diagnostic_charge_enabled', fallback: '0') == '1';
    _charge = double.tryParse((await widget.store.setting('orders.unrepairable_diagnostic_charge', fallback: '0')).replaceAll(',', '.')) ?? 0;
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _complete() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.store.deliverUnrepairableOrder(
        (widget.order['id'] as num).toInt(),
        diagnosticCharge: _chargeEnabled ? _charge : 0,
        paymentMethod: _method,
        paymentReference: _method == 'EFECTIVO' ? '' : _paymentReference.text.trim(),
      );
      widget.onDelivered();
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(centerTitle: true, title: const Text('Entregar equipo')),
    body: SafeArea(
      child: _loading ? const Center(child: CircularProgressIndicator()) : ListView(
        padding: const EdgeInsets.all(18),
        children: [
          GlassCard(child: Column(children: [
            const Icon(Icons.assignment_return_outlined, size: 42, color: Color(0xFF7A243E)),
            const SizedBox(height: 10),
            const Text('Devolución de equipo', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text('Folio ${_str(widget.order['folio'])}', style: const TextStyle(color: Color(0xFF7A243E), fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text('${_str(widget.order['brand'])} ${_str(widget.order['model'])}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          ])),
          const SizedBox(height: 14),
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Cobro de diagnóstico', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            if (_chargeEnabled && _charge > 0) ...[
              Center(child: Text(_money(_charge), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFF7A243E)))),
              const SizedBox(height: 12),
              const Text('Selecciona el medio de pago.', style: TextStyle(fontSize: 11, color: Color(0xFF81778D))),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: _method,
                decoration: const InputDecoration(labelText: 'Medio de pago'),
                items: const [
                  DropdownMenuItem(value: 'EFECTIVO', child: Text('Efectivo')),
                  DropdownMenuItem(value: 'TRANSFERENCIA', child: Text('Transferencia')),
                  DropdownMenuItem(value: 'TARJETA', child: Text('Tarjeta')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _method = value;
                      if (_method == 'EFECTIVO') {
                        _paymentReference.clear();
                      }
                    });
                  }
                },
              ),
              if (_method == 'TRANSFERENCIA' || _method == 'TARJETA') ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _paymentReference,
                  textCapitalization: TextCapitalization.characters,
                  decoration: InputDecoration(
                    labelText: _method == 'TRANSFERENCIA' ? 'Referencia de transferencia' : 'Referencia de tarjeta',
                    hintText: 'Escribe la referencia (opcional)',
                    prefixIcon: const Icon(Icons.tag_outlined),
                  ),
                ),
              ],
            ] else
              const Text('Este diagnóstico no genera ningún cobro. El equipo se entregará sin registrar un movimiento de caja.', style: TextStyle(fontSize: 12, color: Color(0xFF81778D), height: 1.4)),
          ])),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: FilledButton.icon(
          onPressed: _loading || _saving ? null : _complete,
          icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_circle_outline),
          label: Text(_saving ? 'Registrando entrega…' : 'Confirmar entrega'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF7A243E), minimumSize: const Size.fromHeight(54)),
        ),
      ),
    ),
  );
}
