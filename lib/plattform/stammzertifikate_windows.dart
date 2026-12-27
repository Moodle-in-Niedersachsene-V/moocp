// Windows die Zertifikatskette eines Servers prüfen lassen. Dabei lädt
// Windows ein fehlendes Stammzertifikat nach, wie für jeden Browser (E19).
// Synchron und mit Netzzugriff, deshalb nur aus einem eigenen Isolate rufen.

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const _x509UndPkcs7 = 0x10001;

final class _CertChainContext extends Struct {
  @Uint32()
  external int cbSize;
  @Uint32()
  external int dwErrorStatus;
  @Uint32()
  external int dwInfoStatus;
}

// CERT_CHAIN_PARA ohne die optionalen Felder. Die Verschachtelung bleibt:
// Sie bestimmt die Ausrichtung und damit die Größe (x64: 32 Byte).
final class _EnhkeyUsage extends Struct {
  @Uint32()
  external int cUsageIdentifier;
  external Pointer<Pointer<Utf8>> rgpszUsageIdentifier;
}

final class _UsageMatch extends Struct {
  @Uint32()
  external int dwType;
  external _EnhkeyUsage usage;
}

final class _CertChainPara extends Struct {
  @Uint32()
  external int cbSize;
  external _UsageMatch requestedUsage;
}

typedef _CreateNative = Pointer<Void> Function(Uint32, Pointer<Uint8>, Uint32);
typedef _CreateDart = Pointer<Void> Function(int, Pointer<Uint8>, int);
typedef _ChainNative = Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>,
    Pointer<_CertChainPara>, Uint32, Pointer<Void>, Pointer<Pointer<_CertChainContext>>);
typedef _ChainDart = int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>,
    Pointer<_CertChainPara>, int, Pointer<Void>, Pointer<Pointer<_CertChainContext>>);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);

/// Vertraut Windows der Kette zum Zertifikat [der] ohne jeden Fehler?
bool windowsVertrautKette(Uint8List der) {
  final crypt32 = DynamicLibrary.open('crypt32.dll');
  final erzeugen = crypt32.lookupFunction<_CreateNative, _CreateDart>('CertCreateCertificateContext');
  final kette = crypt32.lookupFunction<_ChainNative, _ChainDart>('CertGetCertificateChain');
  final ketteFrei = crypt32.lookupFunction<_FreeNative, _FreeDart>('CertFreeCertificateChain');
  final zertifikatFrei = crypt32.lookupFunction<_FreeNative, _FreeDart>('CertFreeCertificateContext');

  return using((arena) {
    final bytes = arena<Uint8>(der.length);
    bytes.asTypedList(der.length).setAll(0, der);
    final zertifikat = erzeugen(_x509UndPkcs7, bytes, der.length);
    if (zertifikat == nullptr) return false;
    final para = arena<_CertChainPara>();
    para.ref.cbSize = sizeOf<_CertChainPara>();
    final ergebnis = arena<Pointer<_CertChainContext>>();
    try {
      if (kette(nullptr, zertifikat, nullptr, nullptr, para, 0, nullptr, ergebnis) == 0) return false;
      final vertraut = ergebnis.value.ref.dwErrorStatus == 0;
      ketteFrei(ergebnis.value.cast());
      return vertraut;
    } finally {
      zertifikatFrei(zertifikat);
    }
  });
}
