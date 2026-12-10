import 'dart:convert';
import 'dart:io';

import 'package:http/io_client.dart';

/// Optional build-time custom CA PEM for self-hosted Android deployments.
const _optInLocalCaPem = String.fromEnvironment('APOGEUS_LOCAL_CA_PEM');
const _encodedCaPem = String.fromEnvironment('APOGEUS_LOCAL_CA_PEM_B64');

HttpClient ownerTransport({required bool locugard}) {
  if (!locugard || !Platform.isAndroid ||
      (_optInLocalCaPem.trim().isEmpty && _encodedCaPem.isEmpty)) {
    return HttpClient();
  }
  final certificate = _encodedCaPem.isEmpty
      ? utf8.encode(_optInLocalCaPem)
      : base64Decode(_encodedCaPem);
  final trust = SecurityContext(withTrustedRoots: true)
    ..setTrustedCertificatesBytes(certificate);
  return HttpClient(context: trust);
}

IOClient ownerHttpClient({required bool locugard}) =>
    IOClient(ownerTransport(locugard: locugard));
