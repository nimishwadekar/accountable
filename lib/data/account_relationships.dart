import 'models/models.dart';

/// A transfer between two parts of the same physical account reallocates
/// money, so it cannot change the physical balance.
String? validateInternalTransfer(
  Transaction transaction,
  Map<String, Account> accounts,
) {
  if (transaction.type != TransactionType.transfer) return null;
  final source = accounts[transaction.sourceAccountId];
  final destination = accounts[transaction.destinationAccountId];
  if (source == null ||
      destination == null ||
      source.id == destination.id ||
      source.physicalAccountId != destination.physicalAccountId) {
    return null;
  }
  if (transaction.sourceAmount?.minorUnits !=
      transaction.destinationAmount?.minorUnits) {
    return 'Transfers within ${source.physicalAccountId} must use equal amounts.';
  }
  return null;
}
