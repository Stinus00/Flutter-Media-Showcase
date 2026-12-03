// lib/secrets/env.dart
import 'package:envied/envied.dart';

part 'env.g.dart';

@Envied(path: '.env')
abstract class Env {
  @EnviedField(varName: 'API_URL1')
  static const String apiUrl1 = _Env.apiUrl1;

  @EnviedField(varName: 'API_URL2')
  static const String apiUrl2 = _Env.apiUrl2;
  
  @EnviedField(varName: 'API_HEADER')
  static const String apiHeader = _Env.apiHeader;

    @EnviedField(varName: 'API_UUID_Header')
  static const String apiUUID = _Env.apiUUID;

  @EnviedField(varName: 'API_KEY')
  static const String apiKey = _Env.apiKey;
}