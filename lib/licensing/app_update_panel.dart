import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../ui/theme.dart';
import 'app_update_service.dart';

class AppUpdatePanel extends StatefulWidget {
  const AppUpdatePanel({super.key, required this.serverUrlLoader});
  final AppUpdateServerUrlLoader serverUrlLoader;
  @override State<AppUpdatePanel> createState() => _AppUpdatePanelState();
}
class _AppUpdatePanelState extends State<AppUpdatePanel> {
  late final AppUpdateService _service;
  AppUpdateRelease? _release;
  String _status = 'Busca una versión nueva publicada en App Manager.';
  bool _busy = false;
  @override void initState() { super.initState(); _service = AppUpdateService(serverUrlLoader: widget.serverUrlLoader); }

  Future<void> _check() async {
    if (_busy) return;
    setState(() { _busy = true; _release = null; _status = 'Consultando App Manager…'; });
    try {
      final release = await _service.checkLatest();
      final installed = await _service.installedVersionCode();
      if (!mounted) return;
      setState(() { _release = release.versionCode > installed ? release : null;
        _status = release.versionCode > installed ? 'Nueva versión ${release.version} disponible.' : 'eShokFix ya está actualizado (${release.version}).'; });
    } catch (error) { if (mounted) setState(() => _status = 'No se pudo consultar: $error'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _install() async {
    final release = _release; if (release == null || _busy) return;
    setState(() { _busy = true; _status = 'Descargando versión ${release.version}…'; });
    try {
      final apk = await _service.download(release);
      if (!mounted) return;
      if (!await _service.canInstallPackages()) {
        await _service.requestInstallPermission();
        if (mounted) setState(() => _status = 'Permite a eShokFix instalar aplicaciones y vuelve a pulsar Instalar.');
        return;
      }
      await _service.installApk(apk);
      if (mounted) setState(() => _status = 'Android mostrará la confirmación de instalación. Tus datos locales se conservan.');
    } on PlatformException catch (error) {
      if (mounted) setState(() => _status = 'Android rechazó la instalación: ${error.message ?? error.code}');
    } catch (error) { if (mounted) setState(() => _status = 'No se pudo preparar la actualización: $error'); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  @override Widget build(BuildContext context) {
    final available = _release != null;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), border: Border.all(color: eShokBorder)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [Icon(Icons.system_update_alt, color: eShokPurple), SizedBox(width: 9),
          Text('Actualizaciones de eShokFix', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: eShokInk))]),
        const SizedBox(height: 7), Text(_status, style: const TextStyle(fontSize: 11, height: 1.4)),
        const SizedBox(height: 10), SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: _busy ? null : (available ? _install : _check),
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(available ? Icons.download : Icons.refresh),
          label: Text(_busy ? 'Procesando…' : available ? 'Descargar e instalar ${_release!.version}' : 'Buscar actualización'))),
        const SizedBox(height: 5), const Text('Android solicita confirmar la instalación. Solo se acepta el paquete eShokFix con versión superior; Android valida el certificado antes de actualizar.',
          style: TextStyle(fontSize: 9, color: Color(0xFF82788E), height: 1.4))
      ]),
    );
  }
}
