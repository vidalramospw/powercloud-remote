// PowerCloud: alias nombre@dominio para los equipos.
//
// - El cliente registra el alias de SU equipo desde la pantalla principal (PcAliasBoard).
//   El servidor API lo identifica por id + uuid, que ya conoce por el heartbeat.
// - El tecnico escribe "caja01@pw" en "Controlar escritorio remoto" y pcResolveAlias()
//   lo traduce al ID numerico antes de conectar (requiere sesion iniciada).
//
// "pw" es el dominio publico. Los dominios privados (ej. @empresa) piden el codigo de
// registro que PowerCloud entrega al cliente con su plan.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;

import '../common.dart';
import '../common/widgets/login.dart';
import 'config_remota.dart';
import 'textos.dart';
import '../models/platform_model.dart';

const kPcDominioPublico = 'pw';
final _reNombre = RegExp(r'^[a-z0-9][a-z0-9_-]{1,31}$');
final _reDominio = RegExp(r'^[a-z0-9][a-z0-9-]{1,31}$');

/// "caja01@pw" es alias; "123456789@servidor.com" (formato id@servidor de RustDesk) no,
/// porque los dominios de alias no llevan punto, dos puntos ni parametros.
bool pcIsAlias(String texto) {
  final t = texto.trim().toLowerCase();
  final i = t.lastIndexOf('@');
  if (i <= 0) return false;
  return _reNombre.hasMatch(t.substring(0, i)) &&
      _reDominio.hasMatch(t.substring(i + 1));
}

Map<String, dynamic> _json(http.Response resp) {
  try {
    final v = jsonDecode(decode_http_response(resp));
    if (v is Map<String, dynamic>) return v;
  } catch (_) {}
  return {'error': 'HTTP ${resp.statusCode}'};
}

/// Devuelve el ID a usar: el mismo texto si no es alias, el ID resuelto si lo es,
/// o null si no se pudo resolver (ya se mostro el motivo).
/// IDs de PowerCloud Remote (opcionalmente con /r para forzar el relay) o una IP privada
/// (red local, intranet o VPN) con puerto opcional. Se rechazan IP publicas, dominios e
/// id@otro_servidor: fuera de la red propia todo pasa por el servidor de PowerCloud.
bool pcIdPermitido(String id) {
  final t = id.trim();
  if (RegExp(r'^[A-Za-z0-9_-]{1,64}(/r)?$').hasMatch(t)) return true;
  return pcEsIpPrivada(t);
}

bool pcEsIpPrivada(String texto) {
  var t = texto.trim();
  // IPv6 entre corchetes con puerto: [fd00::1]:21118
  final v6 = RegExp(r'^\[([0-9A-Fa-f:]+)\](:\d{1,5})?$').firstMatch(t);
  if (v6 != null) t = v6.group(1)!;
  final v4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(:\d{1,5})?$').firstMatch(t);
  if (v4 != null) {
    final o = [1, 2, 3, 4].map((i) => int.parse(v4.group(i)!)).toList();
    if (o.any((x) => x > 255)) return false;
    return o[0] == 10 ||
        (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
        (o[0] == 192 && o[1] == 168) ||
        (o[0] == 100 && o[1] >= 64 && o[1] <= 127) || // CGNAT: VPN tipo Tailscale
        (o[0] == 169 && o[1] == 254);
  }
  final ip = InternetAddress.tryParse(t);
  if (ip != null && ip.type == InternetAddressType.IPv6) {
    final b0 = ip.rawAddress[0], b1 = ip.rawAddress[1];
    return (b0 & 0xFE) == 0xFC || (b0 == 0xFE && (b1 & 0xC0) == 0x80); // fc00::/7, fe80::/10
  }
  return false;
}

/// Conectarse a otros equipos exige sesion de tecnico. Si no la hay, ofrece iniciarla.
/// Devuelve true si se puede seguir con la conexion.
Future<bool> pcExigirSesion() async {
  if (bind.mainGetLocalOption(key: 'access_token').isNotEmpty) return true;
  final iniciar = await gFFI.dialogManager.show<bool>((setState, close, context) {
    return CustomAlertDialog(
      title: Text(pcT('Sign in required')),
      content: Text(pcT('To connect to other devices, sign in with your PowerCloud technician account.')),
      actions: [
        dialogButton('Cancel', onPressed: () => close(false), isOutline: true),
        dialogButton(pcT('Sign in'), onPressed: () => close(true)),
      ],
      onSubmit: () => close(true),
      onCancel: () => close(false),
    );
  });
  if (iniciar != true) return false;
  final ok = await loginDialog();
  return ok == true && bind.mainGetLocalOption(key: 'access_token').isNotEmpty;
}

/// Opcion por equipo con el alias de PowerCloud con que se le conecto.
const kPcOpcionAlias = 'pc-alias';

/// Linea secundaria de la tarjeta: alias de PowerCloud (si se conoce) y usuario@equipo.
String pcLineaTarjeta(String id, String usuarioEquipo) {
  final alias = bind.mainGetPeerOptionSync(id: id, key: kPcOpcionAlias);
  if (alias.isEmpty) return usuarioEquipo;
  return usuarioEquipo.isEmpty ? alias : '$alias · $usuarioEquipo';
}

/// Texto de la tarjeta en cuadricula: el alias de PowerCloud arriba, destacado, y usuario@equipo
/// abajo; sin alias, solo el equipo.
Widget pcTextoTarjeta(String id, String usuarioEquipo) {
  final alias = bind.mainGetPeerOptionSync(id: id, key: kPcOpcionAlias);
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (alias.isNotEmpty)
        Text(alias,
            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis),
      if (usuarioEquipo.isNotEmpty)
        Text(usuarioEquipo,
            style: const TextStyle(color: Colors.white70, fontSize: 11),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis),
    ],
  );
}

/// Nombre con que se muestra un equipo en el visor del motor propio: el nombre personal que le puso
/// el tecnico, si no el alias de PowerCloud, si no nada (el visor muestra el ID).
String pcNombreEquipo(String id) {
  final personal = bind.mainGetPeerOptionSync(id: id, key: 'alias');
  if (personal.trim().isNotEmpty) return personal.trim();
  return bind.mainGetPeerOptionSync(id: id, key: kPcOpcionAlias);
}

/// Deja el equipo en "Sesiones recientes" al conectarse con el motor propio (la conexion la hace
/// el visor aparte, que no pasa por la lista de la app).
Future<void> pcRegistrarReciente(String id) async {
  await bind.mainSetPeerOption(
      id: id, key: 'pc-ultima-conexion', value: DateTime.now().toUtc().toIso8601String());
  bind.mainLoadRecentPeers();
}

Future<String?> pcResolveAlias(String id) async {
  if (!pcIsAlias(id)) return id;
  if (bind.mainGetLocalOption(key: 'access_token').isEmpty) {
    showToast(pcT('Sign in to PowerCloud Remote to connect by alias'));
    return null;
  }
  try {
    final api = await bind.mainGetApiServer();
    final uri = Uri.parse('$api/api/alias/resolver')
        .replace(queryParameters: {'alias': id.trim().toLowerCase()});
    final resp = await http.get(uri, headers: getHttpHeaders());
    final json = _json(resp);
    final resuelto = json['id'];
    if (resp.statusCode == 200 && resuelto is String && resuelto.isNotEmpty) {
      // Se recuerda el alias para mostrarlo en la tarjeta del equipo (sesiones recientes, favoritos).
      await bind.mainSetPeerOption(
          id: resuelto, key: kPcOpcionAlias, value: id.trim().toLowerCase());
      return resuelto;
    }
    showToast((json['error'] ?? pcT('Could not resolve the alias')).toString());
  } catch (e) {
    showToast(pcT('Could not resolve the alias: %s', e));
  }
  return null;
}

Future<Map<String, dynamic>> _llamarEquipo(
    String ruta, Map<String, dynamic> extra, {bool conSesion = false}) async {
  final api = await bind.mainGetApiServer();
  final body = {
    'id': await bind.mainGetMyId(),
    'uuid': await bind.mainGetUuid(),
    ...extra,
  };
  final resp = await http.post(Uri.parse('$api$ruta'),
      headers: conSesion
          ? {...getHttpHeaders(), 'Content-Type': 'application/json'}
          : {'Content-Type': 'application/json'},
      body: jsonEncode(body));
  return _json(resp);
}

/// Fila "Alias" debajo del ID en la pantalla principal.
class PcAliasBoard extends StatefulWidget {
  const PcAliasBoard({Key? key}) : super(key: key);

  @override
  State<PcAliasBoard> createState() => _PcAliasBoardState();
}

class _PcAliasBoardState extends State<PcAliasBoard> {
  String _alias = '';

  @override
  void initState() {
    super.initState();
    _alias = bind.mainGetLocalOption(key: 'powercloud-alias');
    _refrescar();
  }

  Future<void> _refrescar() async {
    try {
      final json = await _llamarEquipo('/api/alias/mio', {});
      final a = json['alias'];
      if (a is String && mounted) {
        setState(() => _alias = a);
        await bind.mainSetLocalOption(key: 'powercloud-alias', value: a);
      }
    } catch (_) {
      // Sin conexion al servidor API: se muestra el ultimo alias conocido.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Mismo lenguaje visual que el bloque del ID: barra de acento, etiqueta y valor.
    final color = Theme.of(context).textTheme.titleLarge?.color;
    final hayAlias = _alias.isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(left: 6, right: 2, top: 8, bottom: 8),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(width: 0),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('Alias',
                            style: TextStyle(
                                fontSize: 14, color: color?.withOpacity(0.5))),
                        const Spacer(),
                        Tooltip(
                          message: hayAlias ? pcT('Change alias') : pcT('Create alias'),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(15),
                            onTap: () => _dialogo(context),
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: Icon(
                                  hayAlias ? Icons.edit : Icons.add_circle_outline,
                                  size: 18,
                                  color: color?.withOpacity(0.6)),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: GestureDetector(
                      onDoubleTap: hayAlias
                          ? () {
                              Clipboard.setData(ClipboardData(text: _alias));
                              showToast(translate('Copied'));
                            }
                          : null,
                      onTap: hayAlias ? null : () => _dialogo(context),
                      child: Tooltip(
                        message: hayAlias ? _alias : pcT('Create an alias so the technician can find this device easily'),
                        child: Text(
                          hayAlias ? _alias : pcT('No alias'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: hayAlias ? 17 : 14,
                              color: hayAlias ? color : color?.withOpacity(0.4)),
                        ),
                      ),
                    )),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _dialogo(BuildContext context) {
    final partes = _alias.split('@');
    final nombre =
        TextEditingController(text: partes.length == 2 ? partes[0] : '');
    final dominio = TextEditingController(
        text: partes.length == 2 ? partes[1] : pcDominioPredeterminado(kPcDominioPublico));
    final codigo = TextEditingController();
    final usuario = TextEditingController();
    final clave = TextEditingController();
    var msg = '';
    var enProceso = false;
    // Autorizar con un usuario de tecnico de la organizacion en lugar del codigo del dominio.
    var autenticar = false;
    final haySesion = bind.mainGetLocalOption(key: 'access_token').isNotEmpty;

    gFFI.dialogManager.show((setState, close, context) {
      Future<void> guardar() async {
        final n = nombre.text.trim().toLowerCase();
        final d = dominio.text.trim().toLowerCase().isEmpty
            ? kPcDominioPublico
            : dominio.text.trim().toLowerCase();
        if (!_reNombre.hasMatch(n)) {
          setState(() => msg =
              'De 2 a 32 caracteres: letras, numeros, guion o guion bajo');
          return;
        }
        setState(() {
          msg = '';
          enProceso = true;
        });
        try {
          // Con la sesion de tecnico de esta app se autoriza sin pedir nada; si no, con usuario y
          // contrasena que solo se usan para esta autorizacion (no se inicia sesion en este equipo).
          final json = await _llamarEquipo('/api/alias/registrar', {
            'alias': n,
            'dominio': d,
            if (!autenticar && codigo.text.trim().isNotEmpty) 'codigo': codigo.text.trim(),
            if (autenticar && !haySesion) 'usuario': usuario.text.trim(),
            if (autenticar && !haySesion) 'clave': clave.text,
          }, conSesion: autenticar && haySesion);
          clave.clear();
          final a = json['alias'];
          if (a is String && a.isNotEmpty) {
            await bind.mainSetLocalOption(key: 'powercloud-alias', value: a);
            if (mounted) this.setState(() => _alias = a);
            close();
            showToast(pcT('Alias registered: %s', a));
            return;
          }
          setState(() {
            enProceso = false;
            msg = (json['error'] ?? pcT('Could not register the alias')).toString();
          });
        } catch (e) {
          setState(() {
            enProceso = false;
            msg = pcT('Could not connect to the server: %s', e);
          });
        }
      }

      Future<void> quitar() async {
        setState(() => enProceso = true);
        try {
          await _llamarEquipo('/api/alias/quitar', {});
          await bind.mainSetLocalOption(key: 'powercloud-alias', value: '');
          if (mounted) this.setState(() => _alias = '');
          close();
        } catch (e) {
          setState(() {
            enProceso = false;
            msg = pcT('Could not connect to the server: %s', e);
          });
        }
      }

      final esPrivado =
          dominio.text.trim().toLowerCase() != kPcDominioPublico &&
              dominio.text.trim().isNotEmpty;
      return CustomAlertDialog(
        title: Text(pcT('Alias of this device')),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(pcT('With an alias, the PowerCloud technician connects by typing name@domain instead of the ID. You must still accept each connection.')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: nombre,
                    autofocus: true,
                    decoration: InputDecoration(
                        labelText: pcT('Name'), hintText: 'caja01'),
                    onChanged: (_) => setState(() => msg = ''),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Text('@', style: TextStyle(fontSize: 18)),
                ),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: dominio,
                    decoration: InputDecoration(labelText: pcT('Domain')),
                    onChanged: (_) => setState(() => msg = ''),
                  ),
                ),
              ],
            ),
            if (esPrivado) const SizedBox(height: 16),
            if (esPrivado && !autenticar)
              TextField(
                controller: codigo,
                decoration: InputDecoration(
                    labelText: pcT('Domain registration code'),
                    hintText: 'XXXX-XXXX-XXXX'),
              ),
            if (esPrivado && autenticar && haySesion)
              Text(pcT('It will be authorized with the technician session open in this app.')),
            if (esPrivado && autenticar && !haySesion) ...[
              Text(pcT('Sign in with a technician user of the domain organization. The session is not kept on this device.')),
              const SizedBox(height: 8),
              TextField(
                controller: usuario,
                autofocus: true,
                decoration: InputDecoration(labelText: translate('Username')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: clave,
                obscureText: true,
                decoration: InputDecoration(labelText: translate('Password')),
                onSubmitted: (_) => guardar(),
              ),
            ],
            if (esPrivado)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: enProceso
                      ? null
                      : () => setState(() {
                            autenticar = !autenticar;
                            msg = '';
                          }),
                  icon: Icon(autenticar ? Icons.vpn_key_outlined : Icons.person_outline, size: 18),
                  label: Text(autenticar ? pcT('Use the registration code') : pcT('Authenticate')),
                ),
              ),
            if (msg.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(msg, style: const TextStyle(color: Colors.red)),
              ),
            if (enProceso)
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
        actions: [
          if (_alias.isNotEmpty)
            dialogButton('Remove alias', onPressed: quitar, isOutline: true),
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: guardar),
        ],
        onSubmit: guardar,
        onCancel: close,
      );
    });
  }
}
