/// The room's chrome: a greeting from your own clock, and a rotating line about
/// listening. Ported from the website's `lib/greeting.ts` + `lib/quotes.ts`.
/// Pure data + a little date math — no network, nothing sent anywhere.
library;

class Greeting {
  const Greeting(this.hello, this.line);
  final String hello;
  final String line;
}

class _Festival {
  const _Festival(this.year, this.date, this.hello, this.line);
  final String year; // '*' = every year
  final String date; // MM-DD, local
  final String hello;
  final String line;
}

const _festivals = <_Festival>[
  _Festival('*', '01-01', 'Happy New Year', 'A new year, and a fresh playlist to go with it.'),
  _Festival('*', '01-26', 'Happy Republic Day', 'A good day for something with a bit of pride in it.'),
  _Festival('*', '02-14', 'Happy Valentine’s Day', 'Every love song ever written is waiting. Pick one.'),
  _Festival('*', '02-21', 'Happy Mother Language Day', 'Play something in the language you dream in.'),
  _Festival('*', '04-14', 'Happy Ambedkar Jayanti', 'A day for the songs that ask for something better.'),
  _Festival('*', '05-01', 'Happy Labour Day', 'A day off, and a playlist that knows it.'),
  _Festival('*', '06-21', 'Happy World Music Day', 'It is literally the point of today. Put something on.'),
  _Festival('*', '08-15', 'Happy Independence Day', 'Turn something patriotic up a little louder today.'),
  _Festival('*', '09-05', 'Happy Teachers’ Day', 'Play the song someone taught you to love.'),
  _Festival('*', '10-02', 'Happy Gandhi Jayanti', 'Something gentle today. A bhajan, perhaps.'),
  _Festival('*', '10-31', 'Happy Halloween', 'The spooky playlist has been waiting all year for this.'),
  _Festival('*', '11-14', 'Happy Children’s Day', 'Play the songs you loved when you were small.'),
  _Festival('*', '12-25', 'Merry Christmas', 'Carols, or absolutely anything but carols. Both are traditional.'),
  _Festival('*', '12-31', 'Happy New Year’s Eve', 'One last playlist before the year turns.'),
  // 2026
  _Festival('2026', '01-14', 'Happy Makar Sankranti', 'Kites up, music louder.'),
  _Festival('2026', '03-04', 'Happy Holi', 'Colours everywhere. This is the one day the volume knob has no top.'),
  _Festival('2026', '03-20', 'Eid Mubarak', 'Sweetness, family, and something beautiful playing underneath.'),
  _Festival('2026', '09-04', 'Happy Janmashtami', 'A flute somewhere in the mix would not go amiss.'),
  _Festival('2026', '09-14', 'Happy Ganesh Chaturthi', 'Bappa is here. So are the dhols.'),
  _Festival('2026', '10-20', 'Happy Dussehra', 'Good over evil, with a soundtrack.'),
  _Festival('2026', '11-08', 'Happy Diwali', 'Lamps lit, house full, playlist on. Mehfil is the word for exactly this.'),
  // 2027
  _Festival('2027', '01-14', 'Happy Makar Sankranti', 'Kites up, music louder.'),
  _Festival('2027', '03-22', 'Happy Holi', 'Colours everywhere. This is the one day the volume knob has no top.'),
  _Festival('2027', '03-10', 'Eid Mubarak', 'Sweetness, family, and something beautiful playing underneath.'),
  _Festival('2027', '09-04', 'Happy Ganesh Chaturthi', 'Bappa is here. So are the dhols.'),
  _Festival('2027', '10-09', 'Happy Dussehra', 'Good over evil, with a soundtrack.'),
  _Festival('2027', '10-29', 'Happy Diwali', 'Lamps lit, house full, playlist on. Mehfil is the word for exactly this.'),
];

/// A festival greeting resolved to a concrete date/time — for scheduling a
/// notification ahead of the day, so it lands even with the app closed.
class FestivalEvent {
  const FestivalEvent(this.when, this.hello, this.line);
  final DateTime when;
  final String hello;
  final String line;
}

/// The upcoming festivals from [from], each at [hour]:00 local on its date, in
/// chronological order — for scheduling the festive hellos in advance. Resolves
/// '*' (every year) rows to this year and next, and fixed-year rows to their
/// year; keeps only dates still in the future, deduped to one per day.
List<FestivalEvent> upcomingFestivals(DateTime from, {int limit = 12, int hour = 9}) {
  final out = <FestivalEvent>[];
  final everyYears = [from.year, from.year + 1];
  for (final f in _festivals) {
    final parts = f.date.split('-');
    if (parts.length != 2) continue;
    final mm = int.tryParse(parts[0]);
    final dd = int.tryParse(parts[1]);
    if (mm == null || dd == null) continue;
    final years = f.year == '*' ? everyYears : [int.tryParse(f.year)].whereType<int>();
    for (final y in years) {
      final when = DateTime(y, mm, dd, hour);
      if (when.isAfter(from)) out.add(FestivalEvent(when, f.hello, f.line));
    }
  }
  out.sort((a, b) => a.when.compareTo(b.when));
  // One notification per day — a fixed-year row and a '*' row could coincide.
  final seen = <String>{};
  final dedup = <FestivalEvent>[];
  for (final e in out) {
    if (seen.add('${e.when.year}-${e.when.month}-${e.when.day}')) dedup.add(e);
  }
  return dedup.take(limit).toList();
}

/// The festival that falls on [from]'s own date, if any (resolving '*' and
/// fixed-year rows) — regardless of whether [hour] has passed. Lets the app
/// greet someone who opens it ON a festival day but AFTER the morning schedule
/// time, which [upcomingFestivals] (future-only) deliberately drops.
FestivalEvent? todaysFestival(DateTime from, {int hour = 9}) {
  for (final f in _festivals) {
    final parts = f.date.split('-');
    if (parts.length != 2) continue;
    final mm = int.tryParse(parts[0]);
    final dd = int.tryParse(parts[1]);
    if (mm == null || dd == null || mm != from.month || dd != from.day) continue;
    if (f.year != '*' && int.tryParse(f.year) != from.year) continue;
    return FestivalEvent(DateTime(from.year, mm, dd, hour), f.hello, f.line);
  }
  return null;
}

class _Slot {
  const _Slot(this.until, this.hello, this.lines);
  final int until;
  final String hello;
  final List<String> lines;
}

const _times = <_Slot>[
  _Slot(5, 'Still up', [
    'The quiet hours. Headphones, probably.',
    'Nobody else is awake. The good playlists know it.',
    'Late is when the sad ones sound best.',
  ]),
  _Slot(12, 'Good morning', [
    'Start the day with something you already love.',
    'Coffee first, then the playlist. Or both at once.',
    'A gentle one to begin with?',
  ]),
  _Slot(17, 'Good afternoon', [
    'Something to get you through the middle of the day.',
    'Put the phone down. This one screen is enough.',
    'Work sounds better with the right playlist behind it.',
  ]),
  _Slot(21, 'Good evening', [
    'The day is done. Pick something you actually want to hear.',
    'Evenings were made for long playlists.',
    'Wind it down, one song at a time.',
  ]),
  _Slot(24, 'Good night', [
    'One more song. It is always one more song.',
    'Something soft to end on.',
    'The last playlist of the day is the best one.',
  ]),
];

String _pad(int n) => n.toString().padLeft(2, '0');

/// The greeting for [now]; [rotate] picks which of a slot's lines to show.
Greeting greetingFor(DateTime now, [int rotate = 0]) {
  final date = '${_pad(now.month)}-${_pad(now.day)}';
  final year = now.year.toString();

  for (final f in _festivals) {
    if (f.date == date && f.year == year) return Greeting(f.hello, f.line);
  }
  for (final f in _festivals) {
    if (f.date == date && f.year == '*') return Greeting(f.hello, f.line);
  }

  final hour = now.hour;
  final slot = _times.firstWhere((t) => hour < t.until, orElse: () => _times.last);
  return Greeting(slot.hello, slot.lines[rotate.abs() % slot.lines.length]);
}

class Quote {
  const Quote(this.text, {this.who, this.hi = false});
  final String text;
  final String? who;
  final bool hi; // Devanagari — set lang so it reads right
}

const quotes = <Quote>[
  Quote('Where words fail, music speaks.', who: 'Hans Christian Andersen'),
  Quote('Music is the shorthand of emotion.', who: 'Leo Tolstoy'),
  Quote('Without music, life would be a mistake.', who: 'Friedrich Nietzsche'),
  Quote('One good thing about music — when it hits you, you feel no pain.', who: 'Bob Marley'),
  Quote('Music is the moonlight in the gloomy night of life.', who: 'Jean Paul'),
  Quote('After silence, that which comes nearest to expressing the inexpressible is music.', who: 'Aldous Huxley'),
  Quote('Music produces a kind of pleasure which human nature cannot do without.', who: 'Confucius'),
  Quote('He who sings scares away his woes.', who: 'Miguel de Cervantes'),
  Quote('Music is the strongest form of magic.', who: 'Marilyn Manson'),
  Quote('Life seems to go on without effort when I am filled with music.', who: 'George Eliot'),
  Quote('Music can change the world because it can change people.', who: 'Bono'),
  Quote('The only truth is music.', who: 'Jack Kerouac'),
  Quote('Music is the wine that fills the cup of silence.', who: 'Robert Fripp'),
  Quote('A painter paints pictures on canvas. Musicians paint their pictures on silence.', who: 'Leopold Stokowski'),
  Quote('Music washes away from the soul the dust of everyday life.', who: 'Berthold Auerbach'),
  Quote('There is nothing better than music as a means for the uplifting of the soul.', who: 'Rabindranath Tagore'),
  Quote('If I were not a physicist, I would probably be a musician.', who: 'Albert Einstein'),
  Quote('Music is a world within itself, with a language we all understand.', who: 'Stevie Wonder'),
  Quote('Turn up the volume until the day goes quiet.'),
  Quote('A playlist is just a letter you write to yourself.'),
  Quote('Some songs are rooms you can walk back into years later.'),
  Quote('The best song is the one you play twice.'),
  Quote('संगीत वह भाषा है जिसे दिल बिना अनुवाद के समझ लेता है।', hi: true),
  Quote('सुर में डूबा हुआ मन कभी अकेला नहीं होता।', hi: true),
  Quote('जहाँ शब्द थक जाते हैं, वहाँ से संगीत चलना शुरू करता है।', hi: true),
  Quote('संगीत साधना है, और साधना में जल्दबाजी नहीं चलती।', who: 'पंडित रविशंकर', hi: true),
  Quote('गीत वही अच्छा है जो सुनने के बाद भी भीतर बजता रहे।', hi: true),
  Quote('हर दर्द का एक गाना होता है, और हर गाने का एक इंसान।', hi: true),
  Quote('महफ़िल वही सजती है जहाँ सुनने वाले दिल से बैठे हों।', hi: true),
  Quote('रात, तन्हाई और एक पुराना गाना — इससे बेहतर संगत क्या होगी।', hi: true),
  Quote('संगीत में वह ताकत है जो पत्थर को भी पिघला दे।', hi: true),
  Quote('जो सुर से जुड़ गया, वह कभी बिखरता नहीं।', hi: true),
  Quote('एक अच्छा गाना पूरे दिन को माफ़ कर देता है।', hi: true),
  Quote('धुन याद रह जाती है, बाकी सब भूल जाता है।', hi: true),
];

/// The next quote, never the one already showing.
int nextQuote(int previous, int among) {
  if (quotes.length < 2) return 0;
  return among >= previous ? among + 1 : among;
}
