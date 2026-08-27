import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/auth_service.dart';
import '../services/feedback_service.dart';
import '../theme.dart';

/// A word about Mehfil. A message, an optional rating, nothing on the side —
/// the website's feedback form. Goes to the `feedback` collection; a signed-in
/// name rides along only because you chose to be signed in.
class FeedbackSheet extends StatefulWidget {
  const FeedbackSheet({super.key});

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  final _message = TextEditingController();
  final _service = FeedbackService();
  int _rating = 0;
  bool _busy = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _message.text.trim();
    if (message.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Write a little something first.')));
      return;
    }
    setState(() => _busy = true);
    final error = await _service.send(
      message: message,
      rating: _rating == 0 ? null : _rating,
      account: context.read<AuthService>().user,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    final messenger = ScaffoldMessenger.of(context);
    if (error == null) {
      Navigator.of(context).pop();
      messenger.showSnackBar(
          const SnackBar(content: Text('Thank you — that reached us.')));
    } else {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: Container(
          decoration: const BoxDecoration(
            color: AppInk.c800,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 18),
              const Text('Tell us what you think',
                  style: TextStyle(
                      color: Cream.c50, fontSize: 20, fontFamily: 'Montserrat', fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (var i = 1; i <= 5; i++)
                    IconButton(
                      onPressed: () => setState(() => _rating = i == _rating ? 0 : i),
                      icon: Icon(
                        i <= _rating ? Icons.star : Icons.star_border,
                        color: i <= _rating ? Gold.c400 : Cream.c600,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _message,
                maxLines: 4,
                maxLength: FeedbackService.maxMessage,
                style: const TextStyle(color: Cream.c50),
                decoration: InputDecoration(
                  hintText: 'What worked, what did not, what you wish it did…',
                  hintStyle: const TextStyle(color: Cream.c600),
                  filled: true,
                  fillColor: AppInk.c700,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.all(14),
                ),
              ),
              const SizedBox(height: 6),
              FilledButton(
                onPressed: _busy ? null : _send,
                style: FilledButton.styleFrom(
                  backgroundColor: Cream.c50,
                  foregroundColor: AppInk.c900,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppInk.c900))
                    : const Text('Send'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
