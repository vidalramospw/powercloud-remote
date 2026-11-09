// PowerCloud: configuracion que el superadmin define en la consola (Configuracion de la app) y que
// llega a todas las apps sin compilar: dominio predeterminado del alias y datos de soporte.
//
// Se consulta /api/app/config al abrir y cada 4 h; la ultima recibida se guarda en una opcion local
// para usarla sin conexion.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../common.dart';
import '../models/platform_model.dart';
import 'textos.dart';

const _opcion = 'pc-config-remota';
const _cadaCuanto = Duration(hours: 4);

class PcConfigRemota {
  PcConfigRemota._();
  static final instancia = PcConfigRemota._();

  final valor = ValueNotifier<Map<String, dynamic>>({});
  Timer? _timer;

  void iniciar() {
    if (_timer != null) return;
    try {
      final j = jsonDecode(bind.mainGetLocalOption(key: _opcion));
      if (j is Map<String, dynamic>) valor.value = j;
    } catch (_) {}
    Future.delayed(const Duration(seconds: 5), _consultar);
    _timer = Timer.periodic(_cadaCuanto, (_) => _consultar());
  }

  Future<void> _consultar() async {
    try {
      final api = await bind.mainGetApiServer();
      final resp = await http.get(Uri.parse('$api/api/app/config'));
      if (resp.statusCode != 200) return;
      final j = jsonDecode(decode_http_response(resp));
      if (j is! Map<String, dynamic>) return;
      valor.value = j;
      await bind.mainSetLocalOption(key: _opcion, value: jsonEncode(j));
    } catch (e) {
      debugPrint('PowerCloud config remota: $e');
    }
  }

  String texto(String clave) => (valor.value[clave] ?? '').toString().trim();
}

/// Dominio que se propone al crear el alias de este equipo.
String pcDominioPredeterminado(String siNoHay) {
  final d = PcConfigRemota.instancia.texto('dominio_predeterminado').toLowerCase();
  return RegExp(r'^[a-z0-9][a-z0-9-]{1,31}$').hasMatch(d) ? d : siNoHay;
}

/// Datos de soporte y enlaces (si el superadmin los configuro), bajo la version en la pantalla principal.
class PcSoporteBoard extends StatefulWidget {
  const PcSoporteBoard({Key? key}) : super(key: key);

  @override
  State<PcSoporteBoard> createState() => _PcSoporteBoardState();
}

class _PcSoporteBoardState extends State<PcSoporteBoard> {
  @override
  void initState() {
    super.initState();
    PcConfigRemota.instancia.iniciar();
  }

  Future<void> _abrir(String url) async {
    final u = Uri.tryParse(url);
    if (u == null) return;
    try {
      await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: PcConfigRemota.instancia.valor,
      builder: (context, _, __) {
        final c = PcConfigRemota.instancia;
        final tel = c.texto('soporte_telefono');
        final wa = c.texto('soporte_whatsapp');
        final correo = c.texto('soporte_correo');
        final web = c.texto('soporte_web');
        final nota = c.texto('soporte_nota');
        final enlaces = (c.valor.value['enlaces'] is List ? c.valor.value['enlaces'] as List : const [])
            .whereType<Map>()
            .map((e) => (titulo: (e['titulo'] ?? '').toString(), url: (e['url'] ?? '').toString()))
            .where((e) => e.titulo.isNotEmpty && (e.url.startsWith('https://') || e.url.startsWith('http://')))
            .toList();
        if ([tel, wa, correo, web, nota].every((x) => x.isEmpty) && enlaces.isEmpty) {
          return const SizedBox.shrink();
        }
        final color = Theme.of(context).textTheme.titleLarge?.color;
        Widget fila(IconData icono, String texto, VoidCallback alTocar, {String? ayuda}) => Tooltip(
              message: ayuda ?? texto,
              waitDuration: const Duration(milliseconds: 600),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: alTocar,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Icon(icono, size: 15, color: const Color(0xFF38B6E8)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(texto,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: color?.withOpacity(0.85)))),
                  ]),
                ),
              ),
            );
        void copiar(String t) {
          Clipboard.setData(ClipboardData(text: t));
          showToast(translate('Copied'));
        }

        return Container(
          margin: const EdgeInsets.only(left: 14, right: 14, top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(pcT('Support'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color?.withOpacity(0.6))),
              const SizedBox(height: 4),
              if (tel.isNotEmpty) fila(Icons.phone_outlined, tel, () => copiar(tel), ayuda: pcT('Copy')),
              if (wa.isNotEmpty)
                fila(Icons.chat_outlined, 'WhatsApp $wa',
                    () => _abrir('https://wa.me/${wa.replaceAll(RegExp(r'[^0-9]'), '')}')),
              if (correo.isNotEmpty) fila(Icons.mail_outline, correo, () => _abrir('mailto:$correo')),
              if (web.isNotEmpty)
                fila(Icons.public, web.replaceFirst(RegExp(r'^https?://'), ''), () => _abrir(web)),
              for (final e in enlaces) fila(Icons.link, e.titulo, () => _abrir(e.url), ayuda: e.url),
              if (nota.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(nota, style: TextStyle(fontSize: 11.5, color: color?.withOpacity(0.55))),
                ),
            ],
          ),
        );
      },
    );
  }
}
