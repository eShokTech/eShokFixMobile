import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../data/license_key_formatter.dart';
import '../data/multibranch_license_service.dart';
import 'brand_logo.dart';
import 'theme.dart';

class LicenseGate extends StatefulWidget {
  const LicenseGate({
    super.key,
    required this.licensedBuilder,
  });

  final WidgetBuilder licensedBuilder;

  @override
  State<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends State<LicenseGate> {
  final _serialController = TextEditingController(text: 'ESHK-')
    ..selection = const TextSelection.collapsed(offset: 5);
  final _branchController = TextEditingController(text: 'Sucursal principal');
  final _deviceController = TextEditingController(text: 'Dispositivo principal');
  final _invitationController = TextEditingController();

  bool _ready = false;
  bool _busy = false;
  bool _joining = false;
  bool _recoverExistingPrimary = false;
  String? _error;
  MultibranchLicenseState? _license;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      final service = MultibranchLicenseService.shared;
      final current = await service.restore();
      final savedKey = await service.savedCustomerLicenseKey();
      if (!mounted) return;
      if ((current == null || !current.signatureValid) &&
          savedKey != null &&
          savedKey.trim().isNotEmpty) {
        final formatted = EshkLicenseKeyInputFormatter.format(savedKey);
        _serialController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      }
      setState(() {
        _license = current != null && current.signatureValid ? current : null;
        _ready = true;
      });
      if (current != null && current.signatureValid) {
        // Renewal is best-effort. An offline outage must never block local work.
        unawaited(service.refreshIfDue());
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _ready = true;
        });
      }
    }
  }

  Future<void> _activatePrimary() async {
    if (_busy) return;
    final serialNumber = EshkLicenseKeyInputFormatter.format(_serialController.text);
    if (!EshkLicenseKeyInputFormatter.isComplete(serialNumber)) {
      setState(() {
        _error = 'Completa los 16 caracteres de la clave ESHK para continuar.';
      });
      return;
    }
    _serialController.value = TextEditingValue(
      text: serialNumber,
      selection: TextSelection.collapsed(offset: serialNumber.length),
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final state = await MultibranchLicenseService.shared.activatePrimary(
        serverUrl: await MultibranchLicenseService.shared.savedServerUrl(),
        serialNumber: serialNumber,
        deviceLabel: _deviceController.text,
        branchName: _branchController.text,
        recoverExisting: _recoverExistingPrimary,
      );
      if (!mounted) return;
      setState(() {
        _license = state;
        _recoverExistingPrimary = false;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinBranch() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final state = await MultibranchLicenseService.shared.joinBranch(
        serverUrl: MultibranchLicenseService.appManagerUrl,
        invitationCode: _invitationController.text,
        deviceLabel: _deviceController.text,
      );
      if (!mounted) return;
      setState(() => _license = state);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _serialController.dispose();
    _branchController.dispose();
    _deviceController.dispose();
    _invitationController.dispose();
    super.dispose();
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool obscure = false,
    int maxLines = 1,
    TextInputType? keyboardType,
    String? hint,
    String? helperText,
    List<TextInputFormatter>? inputFormatters,
    TextCapitalization textCapitalization = TextCapitalization.none,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      inputFormatters: inputFormatters,
      textCapitalization: textCapitalization,
      minLines: maxLines == 1 ? 1 : 2,
      maxLines: maxLines,
      keyboardType: keyboardType,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helperText,
        alignLabelWithHint: maxLines > 1,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
      ),
    );
  }

  Widget _activationForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment<bool>(
              value: false,
              label: Text('Dispositivo 1'),
              icon: Icon(Icons.home_work_outlined),
            ),
            ButtonSegment<bool>(
              value: true,
              label: Text('Sucursal secundaria'),
              icon: Icon(Icons.store_outlined),
            ),
          ],
          selected: {_joining},
          onSelectionChanged: _busy
              ? null
              : (selection) {
                  setState(() {
                    _joining = selection.first;
                    _error = null;
                  });
                },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF4EFFB),
            borderRadius: BorderRadius.circular(13),
          ),
          child: const Row(
            children: [
              Icon(Icons.verified_user_outlined, color: eShokPurple, size: 20),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Administrado por eShok App Manager. La autoridad de licencias y los datos empresariales permanecen centralizados en tu PC.',
                  style: TextStyle(fontSize: 11, height: 1.4, color: eShokInk),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (!_joining) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _recoverExistingPrimary,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _recoverExistingPrimary = value ?? false;
                    _error = null;
                  }),
            title: const Text(
              'Estoy reinstalando el dispositivo principal',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
            subtitle: const Text(
              'Recupera el cupo principal existente. Si cambió el identificador, la autorización anterior dejará de funcionar.',
              style: TextStyle(fontSize: 10, color: Color(0xFF82788E), height: 1.35),
            ),
          ),
          const SizedBox(height: 4),
        ],
        _field(
          'Nombre de este dispositivo',
          _deviceController,
          hint: 'Ej. Computech principal',
        ),
        const SizedBox(height: 12),
        if (!_joining) ...[
          _field(
            'Clave de licencia empresarial',
            _serialController,
            hint: 'ESHK-XXXX-XXXX-XXXX-XXXX',
            helperText: 'El prefijo ESHK y los guiones se agregan automáticamente. También puedes pegarla sin prefijo.',
            inputFormatters: const [EshkLicenseKeyInputFormatter()],
            textCapitalization: TextCapitalization.characters,
          ),
          const SizedBox(height: 12),
          _field(
            'Nombre de la sucursal principal',
            _branchController,
            hint: 'Sucursal principal',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _activatePrimary,
            icon: const Icon(Icons.verified_user_outlined),
            label: Text(_recoverExistingPrimary ? 'Recuperar licencia principal' : 'Activar dispositivo principal'),
          ),
        ] else ...[
          _field(
            'Código de invitación de un solo uso',
            _invitationController,
            maxLines: 3,
            hint: 'Pega aquí el código recibido desde el dispositivo principal',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _joinBranch,
            icon: const Icon(Icons.link),
            label: const Text('Unirme a la sucursal'),
          ),
        ],
        if (_busy) ...[
          const SizedBox(height: 14),
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          const Text(
            'Validando licencia y firma digital…',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Color(0xFF82788E)),
          ),
        ],
      ],
    );
  }

  Widget _content() {
    if (_license != null) {
      return widget.licensedBuilder(context);
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF7F5FA),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
              shrinkWrap: true,
              children: [
                const Center(child: SizedBox(height: 72, child: BrandLogo())),
                const SizedBox(height: 18),
                const Text(
                  'Activación empresarial',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    color: eShokInk,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Una licencia para la empresa y sus sucursales. '
                  'Activa aquí el dispositivo principal o incorpora este teléfono '
                  'con una invitación de un solo uso.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    color: Color(0xFF82788E),
                  ),
                ),
                const SizedBox(height: 22),
                Card(
                  elevation: 0,
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: const BorderSide(color: eShokBorder),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(17),
                    child: _activationForm(),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    elevation: 0,
                    color: const Color(0xFFFFF1F1),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline, color: Color(0xFFB34B58)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                color: Color(0xFF963E49),
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text(
                  'La licencia se valida en línea al activarse. Después, '
                  'eShokFix conserva el acceso a los datos locales si no hay Internet. '
                  'La renovación de la autorización y la sincronización remota '
                  'se reanudan cuando vuelve la conexión.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFF968DA0),
                    fontSize: 10,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return _content();
  }
}
