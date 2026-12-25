import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

class NetworkService {
  static final NetworkService _instance = NetworkService._internal();
  factory NetworkService() => _instance;
  NetworkService._internal();

  final Connectivity _connectivity = Connectivity();
  final StreamController<bool> _connectionController = StreamController<bool>.broadcast();
  
  Stream<bool> get connectionStream => _connectionController.stream;
  bool _isConnected = true;
  bool get isConnected => _isConnected;

  Future<void> initialize() async {
    await _checkInitialConnection();
    _monitorConnection();
  }

  Future<void> _checkInitialConnection() async {
    final List<ConnectivityResult> results = await _connectivity.checkConnectivity();
    final result = results.isNotEmpty ? results.first : ConnectivityResult.none;
    final status = result != ConnectivityResult.none;
    _isConnected = status;
    debugPrint('حالة الاتصال الأولية: ${status ? "متصل" : "غير متصل"}');
  }

  void _monitorConnection() {
    _connectivity.onConnectivityChanged.listen((List<ConnectivityResult> results) {
      final result = results.isNotEmpty ? results.first : ConnectivityResult.none;
      final bool wasConnected = _isConnected;
      _isConnected = result != ConnectivityResult.none;
      
      if (wasConnected != _isConnected) {
        _connectionController.add(_isConnected);
        debugPrint('تغيرت حالة الاتصال: ${_isConnected ? "متصل" : "غير متصل"}');
      }
    });
  }

  Future<bool> checkConnection() async {
    final List<ConnectivityResult> results = await _connectivity.checkConnectivity();
    final result = results.isNotEmpty ? results.first : ConnectivityResult.none;
    final isConnected = result != ConnectivityResult.none;
    _isConnected = isConnected;
    return isConnected;
  }

  void dispose() {
    _connectionController.close();
  }
}
