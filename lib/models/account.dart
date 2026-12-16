class Account {
  final String name;
  final double balance;
  final double limit;
  final bool locked;

  const Account({
    required this.name,
    required this.balance,
    required this.limit,
    this.locked = false,
  });

  Account copyWith({double? balance, double? limit, bool? locked}) {
    return Account(
      name: name,
      balance: balance ?? this.balance,
      limit: limit ?? this.limit,
      locked: locked ?? this.locked,
    );
  }
}
