import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}

/// All the calls to the Flask backend live here.
class Api {
  static const String base = 'http://127.0.0.1:5001/api';
  static const Map<String, String> _headers = {'Content-Type': 'application/json'};

  static dynamic _decode(http.Response r) {
    dynamic body;
    try {
      body = jsonDecode(r.body);
    } catch (_) {
      throw ApiException('Unexpected response from the server (${r.statusCode}).');
    }
    if (r.statusCode >= 400) {
      throw ApiException(body is Map && body['error'] != null
          ? body['error'].toString()
          : 'Server error (${r.statusCode}).');
    }
    return body;
  }

  static Future<List<Map<String, String>>> procedures() async {
    final r = await http.get(Uri.parse('$base/procedures'));
    final data = _decode(r) as List;
    return data
        .map((e) => <String, String>{
              'id': e['id'] as String,
              'name': e['name'] as String,
            })
        .toList();
  }

  /// Procedures with their source sign-off state (for the patient page and the sign-off dialog).
  static Future<List<ProcedureInfo>> proceduresFull() async {
    final r = await http.get(Uri.parse('$base/procedures'));
    return (_decode(r) as List)
        .map((e) => ProcedureInfo.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// A clinician confirms the source material for one procedure (once, not per patient).
  static Future<void> signoff(String procedureId, String reviewer, {String note = ''}) async {
    final r = await http.post(
      Uri.parse('$base/procedures/$procedureId/signoff'),
      headers: _headers,
      body: jsonEncode({'reviewer': reviewer, 'note': note}),
    );
    _decode(r);
  }

  /// Patient asks for an explanation. The AI writes it and a second AI checks it. 15-40 seconds.
  static Future<PatientView> patientExplain(String procedure, String profile) async {
    final r = await http
        .post(
          Uri.parse('$base/patient/explain'),
          headers: _headers,
          body: jsonEncode({'procedure': procedure, 'profile': profile}),
        )
        .timeout(const Duration(seconds: 240));
    return PatientView.fromJson(_decode(r) as Map<String, dynamic>);
  }

  static Future<PatientView> patientGet(String token) async {
    final r = await http.get(Uri.parse('$base/patient/explanations/$token'));
    return PatientView.fromJson(_decode(r) as Map<String, dynamic>);
  }

  static String patientHandoutUrl(String token) => '$base/patient/explanations/$token/handout.pdf';

  static Future<List<Explanation>> list() async {
    final r = await http.get(Uri.parse('$base/explanations'));
    return (_decode(r) as List)
        .map((e) => Explanation.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static Future<Explanation> get(int id) async {
    final r = await http.get(Uri.parse('$base/explanations/$id'));
    return Explanation.fromJson(_decode(r) as Map<String, dynamic>);
  }

  /// Asks the AI for a new draft. Takes 10-20 seconds.
  static Future<Explanation> generate(String procedure, String profile) async {
    final r = await http
        .post(
          Uri.parse('$base/explanations'),
          headers: _headers,
          body: jsonEncode({'procedure': procedure, 'profile': profile}),
        )
        .timeout(const Duration(seconds: 180));
    return Explanation.fromJson(_decode(r) as Map<String, dynamic>);
  }

  /// Numbers for the Impact page.
  static Future<Map<String, dynamic>> impact() async {
    final r = await http.get(Uri.parse('$base/impact'));
    return _decode(r) as Map<String, dynamic>;
  }

  /// Permanently deletes cases (and their audit history). Returns how many were removed.
  static Future<int> deleteMany(List<int> ids) async {
    final r = await http.post(
      Uri.parse('$base/explanations/delete'),
      headers: _headers,
      body: jsonEncode({'ids': ids}),
    );
    return (_decode(r) as Map<String, dynamic>)['deleted'] as int;
  }

  static Future<Explanation> saveEdits(int id, List<Section> sections) async {
    final r = await http.put(
      Uri.parse('$base/explanations/$id'),
      headers: _headers,
      body: jsonEncode({'sections': sections.map((s) => s.toJson()).toList()}),
    );
    return Explanation.fromJson(_decode(r) as Map<String, dynamic>);
  }

  static Future<Explanation> approve(int id, String reviewer, {String note = ''}) async {
    final r = await http.post(
      Uri.parse('$base/explanations/$id/approve'),
      headers: _headers,
      body: jsonEncode({'reviewer': reviewer, 'note': note}),
    );
    return Explanation.fromJson(_decode(r) as Map<String, dynamic>);
  }

  static Future<Explanation> reject(int id, String reviewer, String note) async {
    final r = await http.post(
      Uri.parse('$base/explanations/$id/reject'),
      headers: _headers,
      body: jsonEncode({'reviewer': reviewer, 'note': note}),
    );
    return Explanation.fromJson(_decode(r) as Map<String, dynamic>);
  }
}
