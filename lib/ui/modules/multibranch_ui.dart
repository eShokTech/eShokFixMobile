part of '../app.dart';

class MultibranchPage extends StatefulWidget {
  const MultibranchPage({super.key, required this.store, required this.currentUser, required this.onLogout});
  final LocalStore store;
  final AuthUser currentUser;
  final VoidCallback onLogout;

  @override
  State<MultibranchPage> createState() => _MultibranchPageState();
}

class _MultibranchPageState extends State<MultibranchPage> {
  final TextEditingController _offerController = TextEditingController();
  final TextEditingController _offerOutputController = TextEditingController();
  final TextEditingController _answerController = TextEditingController();
  final TextEditingController _sourceAnswerController = TextEditingController();
  late final MultibranchTransferService _transfer;
  String _status = 'Listo para conectar.';
  double _progress = 0;
  String? _offerCode;
  String? _answerCode;
  ReceivedBranchSnapshot? _received;
  bool _busy = false;
  bool _isWaiting = false;
  String? _error;
  MultibranchLicenseState? _licenseState;
  String? _invitationCode;
  DateTime? _invitationExpiresAt;
  bool _lecturaBusy = false;
  LecturaSyncResult? _lecturaResult;
  String? _lecturaError;
  DateTime? _lecturaCompletedAt;
  List<Map<String, Object?>> _lecturaPendingInbox = const [];
  bool _canRebindLecturaScope = false;
  String? _localOrganizationScope;

  bool get _isAdmin => widget.currentUser.role.toUpperCase() == 'ADMIN';

  @override
  void initState() {
    super.initState();
    _transfer = MultibranchTransferService.shared;
    _transfer.setProgressListener((message, progress) {
      if (!mounted) return;
      final changed = (progress * 100).floor() != (_progress * 100).floor();
      if (message != _status || changed || _error != _transfer.sessionError) {
        setState(() {
          _status = message;
          _progress = progress;
          _error = _transfer.sessionError;
          _answerCode = _transfer.answerCode;
          _received ??= _transfer.receivedSnapshot;
          if (_answerCode == null) _answerController.clear();
        });
      }
    });
    unawaited(_restoreTransferState());
  }

  Future<void> _restoreTransferState() async {
    await _transfer.restoreSession();
    final licenseState = await MultibranchLicenseService.shared.restore();
    if (!mounted) return;
    setState(() {
      _offerCode = _transfer.offerCode;
      _answerCode = _transfer.answerCode;
      _offerController.text = _transfer.offerDraft;
      _offerOutputController.text = _transfer.offerCode ?? '';
      _answerController.text = _transfer.answerCode ?? '';
      _sourceAnswerController.text = _transfer.answerDraft;
      _received = _transfer.receivedSnapshot;
      _status = _transfer.statusMessage;
      _progress = _transfer.progress;
      _error = _transfer.sessionError;
      _licenseState = licenseState;
    });
    await _refreshLecturaInbox();
    await _refreshLecturaScopeStatus();
    if (licenseState?.syncAuthorized == true) {
      unawaited(_runLecturaSync(silent: true));
    }
    if (_transfer.hasIncomingSession && _received == null) {
      unawaited(_watchIncomingTransfer());
    }
  }

  Future<void> _refreshLecturaInbox() async {
    try {
      final rows = await widget.store.db.query(
        'lectura_inbox',
        where: 'resolved_at IS NULL',
        orderBy: 'sequence DESC',
        limit: 8,
      );
      if (mounted) setState(() => _lecturaPendingInbox = rows);
    } catch (_) {
      // Sync status must never block the workshop.
    }
  }

  Future<void> _refreshLecturaScopeStatus() async {
    try {
      final report = await LecturaSyncService.shared.diagnosticReport(widget.store);
      final scopeStatus = report['scope_status'] is Map
          ? Map<String, Object?>.from(report['scope_status'] as Map)
          : <String, Object?>{};
      final localState = report['local_state'] is Map
          ? Map<String, Object?>.from(report['local_state'] as Map)
          : <String, Object?>{};
      if (!mounted) return;
      setState(() {
        _canRebindLecturaScope =
            _isAdmin && scopeStatus['can_rebind_primary'] == true;
        _localOrganizationScope = localState['organization_scope']?.toString();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _canRebindLecturaScope = false);
    }
  }

  Future<void> _rebindLecturaScope() async {
    if (_lecturaBusy || !_isAdmin || _licenseState?.isPrimaryDevice != true) {
      return;
    }

    final report = await LecturaSyncService.shared.diagnosticReport(widget.store);
    final authorization = report['authorization'] is Map
        ? Map<String, Object?>.from(report['authorization'] as Map)
        : <String, Object?>{};
    final localState = report['local_state'] is Map
        ? Map<String, Object?>.from(report['local_state'] as Map)
        : <String, Object?>{};
    final organizationName =
        authorization['organization_name']?.toString() ?? 'empresa autorizada';
    final localScope =
        localState['organization_scope']?.toString() ?? 'desconocida';
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.sync_lock_rounded, color: eShokPurple),
        title: const Text('Re-vincular base local'),
        content: Text(
          'Esta base conserva la identidad de una licencia anterior.\n\n'
          'Empresa autorizada ahora: $organizationName\n'
          'Identidad local anterior: $localScope\n\n'
          'Se conservarán los clientes, órdenes, inventario, ventas, compras, '
          'caja y demás datos del taller. Solo se reiniciarán los mapas, '
          'cursores y colas de Lectura para publicar una instantánea nueva '
          'en la empresa actual. Los datos remotos de la licencia anterior '
          'no se combinarán.\n\n'
          'Continúa únicamente si esta es la empresa correcta.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Conservar datos y re-vincular'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _lecturaBusy = true;
      _lecturaError = null;
    });
    try {
      await LecturaSyncService.shared.rebindPrimaryOrganizationScope(
        widget.store,
      );
      final result = await LecturaSyncService.shared.syncNow(widget.store);
      await _refreshLecturaInbox();
      await _refreshLecturaScopeStatus();
      if (!mounted) return;
      setState(() {
        _lecturaResult = result;
        _lecturaCompletedAt = DateTime.now();
        _lecturaError = result.failed > 0
            ? 'La base quedó re-vinculada, pero algunas operaciones siguen pendientes. Se conservaron para reintentar.'
            : null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Identidad actualizada. Los datos locales se conservaron y se preparó la sincronización con la empresa autorizada.'),
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _lecturaError = error.toString());
    } finally {
      if (mounted) setState(() => _lecturaBusy = false);
    }
  }

  Future<void> _runLecturaSync({bool silent = false}) async {
    if (_lecturaBusy) return;
    if (_licenseState == null || !_licenseState!.syncAuthorized) {
      if (!silent && mounted) {
        setState(() => _lecturaError = 'La autorización empresarial no está vigente.');
      }
      return;
    }
    if (mounted) {
      setState(() {
        _lecturaBusy = true;
        _lecturaError = null;
      });
    }
    try {
      final result = await LecturaSyncService.shared.syncNow(widget.store);
      if (!mounted) return;
      await _refreshLecturaInbox();
      await _refreshLecturaScopeStatus();
      if (!mounted) return;
      setState(() {
        _lecturaResult = result;
        _lecturaCompletedAt = DateTime.now();
        _lecturaError = result.failed > 0
            ? 'Algunas operaciones no se enviaron. Se conservaron para reintentar.'
            : null;
      });
    } catch (error) {
      if (mounted && !silent) setState(() => _lecturaError = error.toString());
    } finally {
      if (mounted) setState(() => _lecturaBusy = false);
    }
  }

  Future<void> _showLecturaDiagnostics() async {
    try {
      final report = await LecturaSyncService.shared.diagnosticReport(widget.store);
      final formatted = const JsonEncoder.withIndent('  ').convert(report);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Diagnóstico de Lectura eShok'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: SelectableText(
                formatted,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 10, height: 1.35),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cerrar'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: formatted));
                if (!mounted || !dialogContext.mounted) return;
                Navigator.pop(dialogContext);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Diagnóstico JSON copiado. Puedes pegarlo aquí en el chat.')),
                );
              },
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copiar JSON'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo generar el diagnóstico: $error')),
      );
    }
  }

  Widget _lecturaSyncCard() {
    final enabled = _licenseState?.syncAuthorized == true;
    final result = _lecturaResult;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.sync_rounded, color: eShokPurple),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Lectura eShok · sincronización', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
            if (_lecturaBusy)
              const SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                enabled ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                color: enabled ? const Color(0xFF279B70) : const Color(0xFFB8792D),
              ),
          ]),
          const SizedBox(height: 7),
          Text(
            enabled
                ? 'Autorización válida. La app sincroniza clientes, proveedores e inventario con App Manager al iniciar sesión, volver a primer plano y al solicitarlo aquí.'
                : 'Activa o renueva la licencia empresarial para habilitar Lectura.',
            style: const TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.4),
          ),
          if (_canRebindLecturaScope) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5E8),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE7CDA8)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'La base local pertenece a una identidad anterior',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11, color: Color(0xFF80531D)),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Este dispositivo es el principal. Puedes conservar los datos del taller y reiniciar solamente los metadatos de Lectura para esta licencia.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF80531D), height: 1.4),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Identidad local: ${_localOrganizationScope ?? 'desconocida'}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 9, color: Color(0xFF80531D), fontFamily: 'monospace'),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _lecturaBusy ? null : _rebindLecturaScope,
                      icon: const Icon(Icons.sync_lock_rounded),
                      label: const Text('Re-vincular base local a esta empresa'),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (result != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 14,
              runSpacing: 8,
              children: [
                _syncMetric('Enviados', result.pushed),
                _syncMetric('Recibidos', result.pulled),
                _syncMetric('Conflictos', result.conflicts),
                _syncMetric('Pendientes sin adaptador', result.unsupportedPending),
                _syncMetric('Revisión pendiente', result.unresolved),
                _syncMetric('Errores', result.failed),
              ],
            ),
            if (_lecturaCompletedAt != null) ...[
              const SizedBox(height: 6),
              Text(
                'Última ejecución: ${_date(_lecturaCompletedAt!.toIso8601String())} · Cursor ${result.cursor}',
                style: const TextStyle(fontSize: 10, color: Color(0xFF8A8095)),
              ),
            ],
          ],
          if (_lecturaError != null) ...[
            const SizedBox(height: 8),
            Text(
              _lecturaError!,
              style: const TextStyle(fontSize: 10, color: Color(0xFF9B4855)),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: enabled && !_lecturaBusy ? _runLecturaSync : null,
              icon: const Icon(Icons.sync_rounded),
              label: Text(_lecturaBusy ? 'Sincronizando…' : 'Sincronizar ahora'),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _showLecturaDiagnostics,
              icon: const Icon(Icons.bug_report_outlined),
              label: const Text('Ver diagnóstico de sincronización'),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Lectura comparte clientes, proveedores, catálogo, órdenes, ventas, compras, pagos, devoluciones, movimientos de inventario, caja y cortes. Los cambios pendientes se conservan sin sobrescribir operaciones locales; las evidencias incluyen metadatos, mientras el archivo adjunto requiere transferencia propia.',
            style: TextStyle(fontSize: 10, color: Color(0xFF8A8095), height: 1.4),
          ),
          if (_lecturaPendingInbox.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5E8),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE7CDA8)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Operaciones que requieren revisión',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF80531D)),
                  ),
                  const SizedBox(height: 5),
                  ..._lecturaPendingInbox.take(5).map((row) => Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      '${row['entity_type']} · #${row['sequence']} · ${row['reason']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, color: Color(0xFF80531D), height: 1.3),
                    ),
                  )),
                  const SizedBox(height: 4),
                  Text(
                    '${_lecturaPendingInbox.length} operación(es) pendientes de revisión local.',
                    style: const TextStyle(fontSize: 10, color: Color(0xFF80531D), fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _syncMetric(String label, int value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: const Color(0xFFF4EFFB),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      '$label: $value',
      style: const TextStyle(fontSize: 10, color: eShokInk, fontWeight: FontWeight.w700),
    ),
  );

  Future<void> _cancelSession() async {
    await _transfer.disposeConnection();
    if (!mounted) return;
    setState(() {
      _offerCode = null;
      _answerCode = null;
      _received = null;
      _offerController.clear();
      _offerOutputController.clear();
      _answerController.clear();
      _sourceAnswerController.clear();
      _error = null;
    });
  }

  @override
  void dispose() {
    _transfer.setProgressListener(null);
    _offerController.dispose();
    _offerOutputController.dispose();
    _answerController.dispose();
    _sourceAnswerController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createOffer() => _run(() async {
    final code = await _transfer.createOffer();
    if (!mounted) return;
    setState(() {
      _offerCode = code;
      _offerOutputController.text = code;
      _answerCode = null;
      _answerController.clear();
      _sourceAnswerController.clear();
      _received = null;
    });
  });

  Future<void> _createAnswer() => _run(() async {
    final code = await _transfer.acceptOffer(_offerController.text);
    if (!mounted) return;
    setState(() {
      _answerCode = code;
      _answerController.text = code;
      _received = null;
    });
    unawaited(_watchIncomingTransfer());
  });

  Future<void> _watchIncomingTransfer() async {
    if (_isWaiting) return;
    _isWaiting = true;
    try {
      final snapshot = await _transfer.waitForIncomingTransfer();
      if (!mounted) return;
      setState(() {
        _received = snapshot;
        _status = 'Copia recibida y verificada. Aún no se ha importado.';
        _progress = 1;
      });
    } catch (error) {
      if (mounted && _received == null) setState(() => _error = error.toString());
    } finally {
      _isWaiting = false;
    }
  }

  Future<void> _sendSnapshot() => _run(() async {
    await _transfer.sendSnapshot(_sourceAnswerController.text, widget.store);
  });

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Código copiado al portapapeles.')),
    );
  }

  Future<void> _createBranchInvitation() async {
    if (_licenseState == null || _licenseState!.branchRole != 'primary') return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Agregar un dispositivo secundario'),
        content: const Text(
          'En el teléfono nuevo, abre Activación empresarial, selecciona “Sucursal secundaria” e introduce la misma clave ESHK de la empresa y el nombre de la sucursal. La solicitud llegará al dispositivo principal para aprobarla con el PIN de administrador. Ya no se comparten códigos de invitación reutilizables.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  Future<void> _configurePrimaryApprovalPin() async {
    if (_licenseState?.branchRole != 'primary') return;
    final controller = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('PIN para autorizar dispositivos'),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: true,
          maxLength: 6,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: 'Nuevo PIN de seis dígitos',
            helperText: 'Este PIN solo se utiliza en el dispositivo principal para aprobar nuevas sucursales.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Guardar PIN'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (pin == null || !mounted) return;
    await _run(() async {
      final updated = await MultibranchLicenseService.shared
          .configurePrimaryApprovalPin(pin);
      if (!mounted) return;
      setState(() => _licenseState = updated);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PIN de aprobación actualizado en App Manager.')),
      );
    });
  }

  Future<void> _copyInvitation() async {
    final code = _invitationCode;
    if (code == null || code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invitación copiada. Envíala al teléfono de la nueva sucursal.')),
    );
  }

  Widget _licenseCard() {
    final license = _licenseState;
    if (license == null) {
      return const GlassCard(
        child: Text(
          'Este dispositivo no tiene una licencia multisucursal cargada. '
          'Revisa la activación empresarial antes de continuar.',
          style: TextStyle(fontSize: 11, color: Color(0xFF9B4855)),
        ),
      );
    }
    final current = license.syncAuthorized;
    final status = license.remoteRevoked
        ? 'Dispositivo revocado en el servidor'
        : current
            ? 'Autorización firmada vigente'
            : 'Lease vencido: operaciones locales permitidas, sincronización remota pendiente de renovar';
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.verified_user_outlined, color: eShokPurple),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Licencia empresarial', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
            Icon(
              current ? Icons.check_circle : Icons.info_outline,
              color: current ? const Color(0xFF279B70) : const Color(0xFFB8792D),
            ),
          ]),
          const SizedBox(height: 8),
          Text(
            '${license.branchName} · ${license.branchRole == 'primary' ? 'Principal' : 'Secundaria'}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          ),
          const SizedBox(height: 3),
          Text(
            'Sucursal ${license.branchCode} · Límite ${license.branchLimit} sucursales · ${license.devicesPerBranch} dispositivo(s) por sucursal',
            style: const TextStyle(fontSize: 10, color: Color(0xFF7E7489)),
          ),
          if (license.deviceBound) ...[
            const SizedBox(height: 7),
            Text(
              license.branchRole == 'primary'
                  ? 'ID vinculado a este teléfono: ${license.deviceCode}'
                  : 'ID del dispositivo principal de la licencia: ${license.deviceCode}',
              style: const TextStyle(
                fontSize: 10,
                color: Color(0xFF60429E),
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(status, style: TextStyle(
            fontSize: 10,
            color: current ? const Color(0xFF279B70) : const Color(0xFF9A6D35),
          )),
          if (license.branchRole == 'primary') ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _createBranchInvitation,
              icon: const Icon(Icons.add_business_outlined),
              label: const Text('Agregar sucursal / dispositivo'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _configurePrimaryApprovalPin,
              icon: const Icon(Icons.password_outlined),
              label: const Text('Configurar o cambiar PIN de aprobación'),
            ),
          ],
          if (_invitationCode != null) ...[
            const Divider(height: 22),
            const Text('Invitación de un solo uso', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            SelectableText(
              _invitationCode!,
              style: const TextStyle(fontSize: 11, height: 1.4),
            ),
            if (_invitationExpiresAt != null)
              Text(
                'Vence: ${_date(_invitationExpiresAt!.toIso8601String())}',
                style: const TextStyle(fontSize: 10, color: Color(0xFF7E7489)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: _copyInvitation,
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copiar invitación'),
              ),
            ),
          ],
          const SizedBox(height: 6),
          const Text(
            'La licencia autoriza la empresa, la sucursal y el dispositivo. '
            'La sincronización de ventas, inventario y órdenes todavía debe integrarse como motor independiente.',
            style: TextStyle(fontSize: 10, color: Color(0xFF82788E), height: 1.4),
          ),
        ],
      ),
    );
  }

  Future<void> _importSnapshot() async {
    final snapshot = _received;
    if (snapshot == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: Color(0xFFB8792D), size: 34),
        title: const Text('Reemplazar datos de este teléfono'),
        content: Text(
          'Se sustituirán los registros locales por la copia recibida: clientes, equipos, órdenes, inventario, ventas, caja, compras, usuarios, configuración y ${snapshot.evidenceCount} archivo(s) de evidencia. Esta acción no se puede deshacer desde la app. El teléfono que envió la copia no se modifica.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB65E69)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Importar y reemplazar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run(() async {
      await _transfer.importReceivedSnapshot(widget.store);
      await _transfer.disposeConnection();
      await AuthService(widget.store.db).logout();
      widget.store.setAuthenticatedUser(null);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Datos instalados. Inicia sesión con un usuario del taller principal.')),
      );
      widget.onLogout();
    });
  }

  Widget _codeField({
    required String label,
    required TextEditingController controller,
    bool readOnly = false,
  }) => TextField(
    controller: controller,
    readOnly: readOnly,
    minLines: 2,
    maxLines: 4,
    maxLength: 24000,
    keyboardType: TextInputType.multiline,
    onChanged: readOnly
        ? null
        : (value) {
            if (identical(controller, _offerController)) {
              _transfer.saveOfferDraft(value);
            } else if (identical(controller, _sourceAnswerController)) {
              _transfer.saveAnswerDraft(value);
            }
          },
    decoration: InputDecoration(
      labelText: label,
      alignLabelWithHint: true,
      hintText: 'Pega aquí el código completo',
      helperText: readOnly ? 'Comparte el código completo, sin modificarlo.' : null,
    ),
  );

  Widget _offerSection() => GlassCard(
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.upload_rounded, color: eShokPurple),
        SizedBox(width: 8),
        Expanded(child: Text('Teléfono principal · Enviar datos', style: TextStyle(fontWeight: FontWeight.w900))),
      ]),
      const SizedBox(height: 6),
      const Text(
        'Genera una invitación y compártela con el segundo teléfono. Puedes cambiar a WhatsApp o bloquear la pantalla: la sesión permanecerá activa y al regresar encontrarás los códigos y el estado guardados.',
        style: TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.4),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: _busy ? null : _createOffer,
        icon: const Icon(Icons.link),
        label: Text(_offerCode == null ? 'Generar código de conexión' : 'Generar nueva invitación'),
      ),
      if (_offerCode != null) ...[
        const SizedBox(height: 10),
        _codeField(label: 'Código para el teléfono receptor', controller: _offerOutputController, readOnly: true),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(onPressed: () => _copy(_offerCode!), icon: const Icon(Icons.copy), label: const Text('Copiar invitación')),
        ),
        const Divider(height: 24),
        _codeField(label: 'Respuesta que te envía el segundo teléfono', controller: _sourceAnswerController),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _sendSnapshot,
          icon: const Icon(Icons.send_rounded),
          label: const Text('Enviar copia completa'),
        ),
      ],
    ]),
  );


  Widget _receiveSection() => GlassCard(
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [
        Icon(Icons.download_rounded, color: eShokPurple),
        SizedBox(width: 8),
        Expanded(child: Text('Segundo teléfono · Recibir datos', style: TextStyle(fontWeight: FontWeight.w900))),
      ]),
      const SizedBox(height: 6),
      const Text(
        'Pega la invitación del teléfono principal y genera una respuesta. Puedes salir a WhatsApp o bloquear el teléfono; la recepción seguirá activa en segundo plano.',
        style: TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.4),
      ),
      const SizedBox(height: 12),
      _codeField(label: 'Invitación recibida', controller: _offerController),
      FilledButton.icon(
        onPressed: _busy || _answerCode != null ? null : _createAnswer,
        icon: const Icon(Icons.verified_user_outlined),
        label: const Text('Aceptar invitación y generar respuesta'),
      ),
      if (_answerCode != null) ...[
        const SizedBox(height: 10),
        _codeField(label: 'Respuesta para el teléfono principal', controller: _answerController, readOnly: true),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(onPressed: () => _copy(_answerCode!), icon: const Icon(Icons.copy), label: const Text('Copiar respuesta')),
        ),
      ],
      if (_received != null) ...[
        const Divider(height: 24),
        const Row(children: [
          Icon(Icons.verified_rounded, color: Color(0xFF279B70)),
          SizedBox(width: 8),
          Expanded(child: Text('Copia recibida y verificada', style: TextStyle(fontWeight: FontWeight.w900))),
        ]),
        const SizedBox(height: 6),
        Text(
          '${_received!.fileCount} archivo(s) · ${(_received!.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB · ${_received!.evidenceCount} evidencia(s)',
          style: const TextStyle(fontSize: 11, color: Color(0xFF7E7489)),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _busy ? null : _importSnapshot,
          icon: const Icon(Icons.move_to_inbox_outlined),
          label: const Text('Importar datos en este teléfono'),
        ),
      ],
    ]),
  );


  @override
  Widget build(BuildContext context) {
    if (!_isAdmin) {
      return const PageFrame(
        child: EmptyState(
          title: 'Acceso solo para administrador',
          message: 'La interconexión transfiere usuarios y datos completos del taller. Inicia sesión con la cuenta administradora.',
        ),
      );
    }
    return PageFrame(
      child: ListView(children: [
        const SectionHeading(
          'Interconexión multisucursal',
          subtitle: 'Primera copia entre dos teléfonos, incluso usando redes diferentes.',
        ),
        const SizedBox(height: 10),
        _licenseCard(),
        const SizedBox(height: 12),
        _lecturaSyncCard(),
        const SizedBox(height: 12),
        const GlassCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Conexión directa de teléfono a teléfono', style: TextStyle(fontWeight: FontWeight.w900)),
            SizedBox(height: 6),
            Text(
              'Los códigos solo coordinan la conexión. La base SQLite y las evidencias viajan por un canal P2P cifrado; no se suben a una nube de eShokFix. Esta primera fase realiza una copia inicial en un solo sentido, no sincronización automática continua.',
              style: TextStyle(fontSize: 11, color: Color(0xFF7E7489), height: 1.45),
            ),
            SizedBox(height: 8),
            Text(
              'Ambos teléfonos necesitan Internet. Puedes cambiar de app o bloquear la pantalla sin cancelar la sesión: Android mostrará una notificación mientras permanezca activa. No fuerces la detención de eShokFix ni lo cierres desde Ajustes. La conexión directa puede fallar con algunos NAT/CGNAT; en esos casos será necesario incorporar un relay TURN.',
              style: TextStyle(fontSize: 10, color: Color(0xFF9A6D35), height: 1.4),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        if (_busy || _progress > 0) ...[
          GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_status, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _progress == 0 ? null : _progress),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Text('${(_progress * 100).round()}%', style: const TextStyle(fontSize: 10, color: Color(0xFF7E7489)))),
              if (_transfer.sessionActive)
                TextButton.icon(
                  onPressed: _busy ? null : _cancelSession,
                  icon: const Icon(Icons.cancel_outlined, size: 15),
                  label: const Text('Cancelar sesión'),
                ),
            ]),
          ])),
          const SizedBox(height: 12),
        ],
        if (_error != null) ...[
          GlassCard(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.error_outline, color: Color(0xFFB65E69)),
            const SizedBox(width: 8),
            Expanded(child: Text(_error!, style: const TextStyle(fontSize: 11, color: Color(0xFF9B4855)))),
          ])),
          const SizedBox(height: 12),
        ],
        _offerSection(),
        const SizedBox(height: 12),
        _receiveSection(),
      ]),
    );
  }
}
