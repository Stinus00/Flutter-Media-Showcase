// lib/secrets/env.dart
import 'package:envied/envied.dart';

part 'env.g.dart';

@Envied(path: '.env', obfuscate: true)
abstract class Env {
  @EnviedField(varName: 'API_URL1')
  static final String apiUrl1 = _Env.apiUrl1;

  @EnviedField(varName: 'API_URL2')
  static final String apiUrl2 = _Env.apiUrl2;
  
  @EnviedField(varName: 'API_HEADER')
  static final String apiHeader = _Env.apiHeader;

  @EnviedField(varName: 'API_UUID_HEADER')
  static final String apiUUID = _Env.apiUUID;

  @EnviedField(varName: 'API_KEY')
  static final String apiKey = _Env.apiKey;
}