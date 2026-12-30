import 'package:flutter/services.dart';

import '../models/assessment.dart';

class AssessmentRepository {
  AssessmentRepository({
    AssetBundle? assetBundle,
    this.bankPath = 'assets/content/assessment/bank-v1.json',
  }) : _assetBundle = assetBundle ?? rootBundle;

  final AssetBundle _assetBundle;
  final String bankPath;
  Future<AssessmentBank>? _bankFuture;

  Future<AssessmentBank> loadBank() => _bankFuture ??= _loadBank();

  Future<AssessmentBank> _loadBank() async {
    final source = await _assetBundle.loadString(bankPath);
    final bank = AssessmentBank.decode(source);
    if (bank.generatorVersion != 'assessment-bank-generator-v2') {
      throw const FormatException('Unexpected legacy assessment bank');
    }
    return bank;
  }

  Future<AssessmentBank>? _expandedBankFuture;
  Future<AssessmentBank> loadExpandedBank() =>
      _expandedBankFuture ??= _loadExpandedBank();
  Future<AssessmentBank> _loadExpandedBank() async {
    final source = await _assetBundle.loadString(
      'assets/content/assessment/bank-v2.json',
    );
    final bank = AssessmentBank.decode(source);
    if (bank.generatorVersion != 'assessment-bank-generator-v3-expanded') {
      throw const FormatException('Unexpected expanded assessment bank');
    }
    return bank;
  }
}
