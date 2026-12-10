import 'dart:convert';
import 'dart:io';

import 'package:http/io_client.dart';

/// Optional build-time custom CA PEM for self-hosted Android deployments.
const _optInLocalCaPem = String.fromEnvironment('APOGEUS_LOCAL_CA_PEM');

HttpClient ownerTransport({required bool locugard}) {
  if (!locugard || !Platform.isAndroid || _optInLocalCaPem.trim().isEmpty) {
    return HttpClient();
  }
  final trust = SecurityContext(withTrustedRoots: true)
    ..setTrustedCertificatesBytes(utf8.encode(_optInLocalCaPem));
  return HttpClient(context: trust);
}

IOClient ownerHttpClient({required bool locugard}) =>
    IOClient(ownerTransport(locugard: locugard));
