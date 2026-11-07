// PowerCloud: textos propios en el idioma del usuario.
//
// La clave es el texto en ingles (asi se ve en cualquier idioma sin traduccion) y la
// traduccion vive en src/lang/<idioma>.rs, como el resto del programa.
// Un valor variable se marca con %s en la clave.

import '../common.dart';
import '../consts.dart';
import '../models/platform_model.dart';

/// Nombre visible del programa (el tecnico, sin espacio, es para carpetas y servicio).
const kPcNombre = 'PowerCloud Remote';

String pcT(String clave, [Object? valor]) {
  final t = translate(clave);
  return valor == null ? t : t.replaceFirst('%s', valor.toString());
}

/// Politica de privacidad publica en el idioma del programa (la pide Google Play).
String pcUrlPrivacidad() {
  var lang = bind.mainGetLocalOption(key: kCommConfKeyLang);
  if (lang.isEmpty || lang == 'default') lang = localeName;
  final espanol = lang.toLowerCase().startsWith('es');
  return 'https://monitoreo.powercloud.com.sv/${espanol ? 'privacidad' : 'privacy'}';
}
