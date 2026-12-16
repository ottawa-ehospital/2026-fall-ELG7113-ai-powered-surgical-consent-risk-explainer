import 'package:flutter/material.dart';

import 'case_list_page.dart';
import 'patient_page.dart';
import 'theme.dart';

void main() => runApp(const ConsentApp());

class ConsentApp extends StatelessWidget {
  const ConsentApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Patients open  http://localhost:<port>/?view=patient ; clinicians open the plain address.
    final patient = Uri.base.queryParameters['view'] == 'patient';
    return MaterialApp(
      title: patient ? 'Understand your surgery' : 'Consent Explainer',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: patient ? const PatientPage() : const CaseListPage(),
    );
  }
}
