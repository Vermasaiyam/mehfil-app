/// A signed-in listener. The website's `Account`, one-for-one.
class Account {
  const Account({
    required this.uid,
    required this.name,
    required this.email,
    this.photo,
  });

  final String uid;
  final String name;
  final String email;
  final String? photo;
}
