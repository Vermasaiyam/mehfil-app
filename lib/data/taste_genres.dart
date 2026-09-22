/// The onboarding wizard's picker seed: genres, each with a curated list of
/// popular artists. Mehfil has no catalogue of its own — songs are fetched at
/// runtime by searching JioSaavn for the picked artists/genres — so this is
/// only the list the listener chooses FROM. Broad, Spotify-style coverage,
/// JioSaavn-catalogue-friendly (Indian languages + global pop/hip-hop/EDM/K-pop/
/// Latin/R&B, which JioSaavn carries). Kept in step with the website's copy
/// (lib/tasteGenres.ts) so the two apps offer the same choices.
library;

import '../services/market.dart';

class Genre {
  const Genre(this.id, this.label, this.emoji, this.artists);
  final String id;
  final String label;
  final String emoji;
  final List<String> artists;
}

const List<Genre> kGenres = [
  Genre('bollywood', 'Bollywood', '🎬', [
    'Arijit Singh', 'Pritam', 'Shreya Ghoshal', 'A.R. Rahman', 'Sonu Nigam',
    'Neha Kakkar', 'Amit Trivedi', 'Jubin Nautiyal', 'Vishal-Shekhar',
    'Sachin-Jigar', 'Tanishk Bagchi', 'Darshan Raval',
  ]),
  Genre('punjabi', 'Punjabi', '🪘', [
    'Diljit Dosanjh', 'AP Dhillon', 'Sidhu Moose Wala', 'Karan Aujla',
    'Guru Randhawa', 'Shubh', 'Ammy Virk', 'B Praak', 'Jass Manak',
    'Yo Yo Honey Singh', 'Ranjit Bawa', 'Nimrat Khaira',
  ]),
  Genre('romance', 'Romance', '❤️', [
    'Arijit Singh', 'Atif Aslam', 'Armaan Malik', 'Shreya Ghoshal',
    'Jubin Nautiyal', 'Rahat Fateh Ali Khan', 'Palak Muchhal', 'Darshan Raval',
    'KK', 'Neeti Mohan', 'Mohit Chauhan', 'Ash King',
  ]),
  Genre('pop', 'Global Pop', '✨', [
    'Taylor Swift', 'The Weeknd', 'Ed Sheeran', 'Dua Lipa', 'Justin Bieber',
    'Billie Eilish', 'Ariana Grande', 'Bruno Mars', 'Coldplay', 'Charlie Puth',
    'Post Malone', 'Selena Gomez',
  ]),
  Genre('hiphop', 'Hip-Hop', '🎤', [
    'Divine', 'Raftaar', 'Badshah', 'KR\$NA', 'Seedhe Maut', 'Emiway Bantai',
    'MC Stan', 'Ikka', 'Naezy', 'Dino James', 'Raga', 'Kendrick Lamar',
  ]),
  Genre('nineties', '90s Nostalgia', '📼', [
    'Kumar Sanu', 'Alka Yagnik', 'Udit Narayan', 'Kishore Kumar',
    'Lata Mangeshkar', 'Sonu Nigam', 'Abhijeet', 'Anuradha Paudwal',
    'A.R. Rahman', 'Hariharan', 'Kavita Krishnamurthy', 'Jatin-Lalit',
  ]),
  Genre('indie', 'Indie', '🎸', [
    'Prateek Kuhad', 'Anuv Jain', 'The Local Train', 'When Chai Met Toast',
    'Ritviz', 'Taba Chake', 'Osho Jain', 'Peter Cat Recording Co', 'Lifafa',
    'Zaeden', 'Sanam', 'Kaavish',
  ]),
  Genre('devotional', 'Devotional', '🕉️', [
    'Kailash Kher', 'Anup Jalota', 'Hariharan', 'Jagjit Singh',
    'Anuradha Paudwal', 'Shankar Mahadevan', 'Suresh Wadkar',
    'Hansraj Raghuwanshi', 'Maithili Thakur', 'Lata Mangeshkar', 'Krishna Das',
    'Sonu Nigam',
  ]),
  Genre('sufi', 'Sufi', '🎶', [
    'Rahat Fateh Ali Khan', 'Nusrat Fateh Ali Khan', 'Kailash Kher',
    'A.R. Rahman', 'Abida Parveen', 'Harshdeep Kaur', 'Kavita Seth',
    'Jubin Nautiyal', 'Farhan Saeed', 'Shafqat Amanat Ali', 'Sain Zahoor',
    'Nooran Sisters',
  ]),
  Genre('dance', 'Dance / EDM', '🔊', [
    'Guru Randhawa', 'Badshah', 'Yo Yo Honey Singh', 'Nucleya', 'Alan Walker',
    'Marshmello', 'David Guetta', 'KSHMR', 'Ritviz', 'DJ Snake', 'Calvin Harris',
    'Zaeden',
  ]),
  Genre('rock', 'Rock', '🤘', [
    'Coldplay', 'Linkin Park', 'Imagine Dragons', 'Arctic Monkeys',
    'The Local Train', 'Indian Ocean', 'Parikrama', 'OneRepublic', 'Maroon 5',
    'Agnee', 'Green Day', 'Nirvana',
  ]),
  Genre('kpop', 'K-Pop', '🇰🇷', [
    'BTS', 'BLACKPINK', 'TWICE', 'Stray Kids', 'SEVENTEEN', 'EXO', 'NCT 127',
    'Red Velvet', 'IU', 'TXT', 'ITZY', 'aespa',
  ]),
  Genre('latin', 'Latin', '💃', [
    'Bad Bunny', 'Shakira', 'J Balvin', 'Karol G', 'Daddy Yankee', 'Maluma',
    'Rosalía', 'Ozuna', 'Enrique Iglesias', 'Luis Fonsi', 'Rauw Alejandro',
    'Anitta',
  ]),
  Genre('rnb', 'R&B / Soul', '🎷', [
    'The Weeknd', 'SZA', 'Frank Ocean', 'Beyoncé', 'Rihanna', 'Usher',
    'Chris Brown', 'Alicia Keys', 'John Legend', 'Miguel', 'Daniel Caesar',
    'H.E.R.',
  ]),
  Genre('tamil', 'Tamil', '🌴', [
    'A.R. Rahman', 'Anirudh Ravichander', 'Yuvan Shankar Raja', 'Sid Sriram',
    'Harris Jayaraj', 'G.V. Prakash Kumar', 'Santhosh Narayanan',
    'Devi Sri Prasad', 'Shankar Mahadevan', 'Hiphop Tamizha', 'D. Imman',
    'Dhanush',
  ]),
  Genre('telugu', 'Telugu', '🌟', [
    'Devi Sri Prasad', 'Thaman S', 'Anirudh Ravichander', 'Sid Sriram',
    'S. P. Balasubrahmanyam', 'Armaan Malik', 'Mangli', 'Kaala Bhairava',
    'M. M. Keeravani', 'Sunidhi Chauhan', 'Chinmayi', 'Geetha Madhuri',
  ]),
  Genre('kannada', 'Kannada', '🌺', [
    'Vijay Prakash', 'Sonu Nigam', 'Sanjith Hegde', 'Vasuki Vaibhav',
    'Armaan Malik', 'Arjun Janya', 'V. Harikrishna', 'Raghu Dixit',
    'Chandan Shetty', 'Shreya Ghoshal', 'Anirudh Ravichander', 'Rajesh Krishnan',
  ]),
  Genre('malayalam', 'Malayalam', '🥥', [
    'K. J. Yesudas', 'Vidyasagar', 'Gopi Sundar', 'Sushin Shyam',
    'Vineeth Sreenivasan', 'Shreya Ghoshal', 'Sithara Krishnakumar',
    'Najim Arshad', 'K. S. Chithra', 'Vijay Yesudas', 'Dabzee', 'Sooraj Santhosh',
  ]),
  Genre('bengali', 'Bengali', '🎻', [
    'Arijit Singh', 'Shreya Ghoshal', 'Anupam Roy', 'Rupankar', 'Nachiketa',
    'Rupam Islam', 'Lagnajita Chakraborty', 'Iman Chakraborty', 'Shaan',
    'Kabir Suman', 'Anweshaa', 'Somlata',
  ]),
  Genre('marathi', 'Marathi', '🚩', [
    'Ajay-Atul', 'Shankar Mahadevan', 'Avadhoot Gupte', 'Bela Shende',
    'Vaishali Samant', 'Adarsh Shinde', 'Hariharan', 'Swapnil Bandodkar',
    'Rahul Deshpande', 'Sonu Nigam', 'Shreya Ghoshal', 'Nilesh Moharir',
  ]),
  Genre('bhojpuri', 'Bhojpuri', '🌾', [
    'Pawan Singh', 'Khesari Lal Yadav', 'Dinesh Lal Yadav', 'Ritesh Pandey',
    'Pramod Premi Yadav', 'Arvind Akela Kallu', 'Ankush Raja', 'Neelkamal Singh',
    'Shilpi Raj', 'Antra Singh Priyanka', 'Gunjan Singh', 'Samar Singh',
  ]),
  Genre('ghazal', 'Ghazal', '🌹', [
    'Jagjit Singh', 'Ghulam Ali', 'Mehdi Hassan', 'Pankaj Udhas', 'Talat Aziz',
    'Anup Jalota', 'Begum Akhtar', 'Hariharan', 'Farida Khanum', 'Chitra Singh',
    'Rahat Fateh Ali Khan', 'Abida Parveen',
  ]),
  Genre('lofi', 'Lo-fi & Chill', '🌙', [
    'Prateek Kuhad', 'Anuv Jain', 'Ritviz', 'Taba Chake', 'Lauv', 'Joji',
    'Powfu', 'Rex Orange County', 'Clairo', 'Cigarettes After Sex',
    'Arijit Singh', 'Zaeden',
  ]),
  Genre('workout', 'Workout', '🏋️', [
    'Eminem', 'Imagine Dragons', 'David Guetta', 'Dua Lipa', 'Badshah',
    'Yo Yo Honey Singh', 'The Weeknd', 'Marshmello', 'KSHMR', 'Diljit Dosanjh',
    'DJ Snake', 'Sia',
  ]),
  Genre('classical', 'Classical', '🎼', [
    'Ravi Shankar', 'Zakir Hussain', 'Pandit Bhimsen Joshi', 'Hariprasad Chaurasia',
    'L. Subramaniam', 'Shivkumar Sharma', 'Ludovico Einaudi', 'Ólafur Arnalds',
    'M. S. Subbulakshmi', 'Kaushiki Chakraborty', 'Rahul Sharma', 'Niladri Kumar',
  ]),
];

/// Seed queries for the "Popular right now" fallback shown when someone skips
/// the wizard — a mix so the empty home always has something to play.
const List<String> kPopularSeeds = [
  'trending', 'top hits', 'Arijit Singh', 'Diljit Dosanjh', 'party',
];

/// THE SAME PICKER, LED BY GLOBAL MUSIC — for a listener outside South Asia.
///
/// Which is not a translation of the list above: it is the same genres in a
/// different order, and, for the genres whose artists were Indian by default,
/// a different twelve. "Hip-Hop" offering Divine and Raftaar is right in Pune
/// and wrong in Ohio; "Lo-fi" and "Workout" were the same story. The Indian
/// genres stay in the list, further down, because most of the people opening
/// Mehfil abroad are looking for exactly those.
///
/// SEEDS ARE ARTIST NAMES, NEVER DESCRIPTIONS. JioSaavn's search is weighted
/// to India: "top english songs" returns Kiya Kiya, "pop hits" returns Popat
/// Bole. An artist's name returns that artist. Every name below was checked
/// against the live catalogue for that reason — the ones that came back as
/// something else entirely (Drake → a Punjabi song called Drake, Queen → a
/// Haryanvi one, Erik Satie → a Tamil one) are deliberately not here.
///
/// Mirrored in the website's lib/tasteGenres.ts.
const List<String> _kGlobalOrder = [
  'pop', 'hiphop', 'rnb', 'rock', 'dance', 'indie', 'lofi', 'kpop', 'latin', 'workout',
  'romance', 'nineties', 'classical', 'bollywood', 'punjabi', 'sufi', 'devotional', 'ghazal',
  'tamil', 'telugu', 'kannada', 'malayalam', 'bengali', 'marathi', 'bhojpuri',
];

const Map<String, List<String>> _kGlobalArtists = {
  'hiphop': [
    'Kendrick Lamar', 'Travis Scott', 'J. Cole', 'Eminem', 'Nicki Minaj',
    '21 Savage', 'Doja Cat', 'Tyler, The Creator', 'Cardi B', 'Metro Boomin',
    'Kanye West', 'A\$AP Rocky',
  ],
  'rock': [
    'Coldplay', 'Linkin Park', 'Imagine Dragons', 'Arctic Monkeys', 'Foo Fighters',
    'Red Hot Chili Peppers', 'The Killers', 'OneRepublic', 'Maroon 5', 'Green Day',
    'Metallica', 'AC/DC',
  ],
  'dance': [
    'Calvin Harris', 'David Guetta', 'Avicii', 'Marshmello', 'Alan Walker', 'Tiesto',
    'Kygo', 'Martin Garrix', 'Swedish House Mafia', 'Zedd', 'Skrillex', 'DJ Snake',
  ],
  'indie': [
    'Arctic Monkeys', 'Hozier', 'The 1975', 'Phoebe Bridgers', 'Glass Animals',
    'Mac DeMarco', 'Cage The Elephant', 'Lord Huron', 'Bon Iver', 'Tame Impala',
    'Florence + The Machine', 'Beabadoobee',
  ],
  'lofi': [
    'Clairo', 'Rex Orange County', 'Cigarettes After Sex', 'Lauv', 'Powfu',
    'Beabadoobee', 'Mac DeMarco', 'Daniel Caesar', 'Jeremy Zucker', 'Chelsea Cutler',
    'Still Woozy', 'Lord Huron',
  ],
  'romance': [
    'Ed Sheeran', 'Adele', 'John Legend', 'Sam Smith', 'Lana Del Rey', 'Shawn Mendes',
    'Lewis Capaldi', 'Bruno Mars', 'Christina Perri', 'James Arthur', 'Jason Mraz',
    'Alicia Keys',
  ],
  'nineties': [
    'Backstreet Boys', 'Spice Girls', 'Mariah Carey', 'Whitney Houston',
    'Michael Jackson', 'Celine Dion', 'Bryan Adams', 'Savage Garden', 'Ace of Base',
    'Aqua', 'Britney Spears', 'Bon Jovi',
  ],
  'workout': [
    'Eminem', 'Imagine Dragons', 'The Weeknd', 'Dua Lipa', 'David Guetta', 'Kanye West',
    'Travis Scott', 'Linkin Park', 'AC/DC', 'Metallica', 'Marshmello', 'Foo Fighters',
  ],
  'classical': [
    'Ludovico Einaudi', 'Olafur Arnalds', 'Max Richter', 'Hans Zimmer', 'Yiruma',
    'Ennio Morricone', 'John Williams', 'Joe Hisaishi', 'Nils Frahm',
    'Ludwig van Beethoven', 'Johann Sebastian Bach', 'Lindsey Stirling',
  ],
};

/// The "Popular right now" fallback, for a listener outside South Asia.
const List<String> kPopularSeedsGlobal = [
  'Taylor Swift', 'The Weeknd', 'Ed Sheeran', 'Dua Lipa', 'Billie Eilish',
];

/// The picker as this market should see it: same genres, its own order, and the
/// global artist lists where there is one. Pure, so the ordering is testable;
/// anything missing from the order list keeps its place at the end rather than
/// vanishing, so adding a genre can never drop it from half the world.
List<Genre> genresFor(Market m) {
  if (m == Market.india) return kGenres;
  final ranked = [
    for (final g in kGenres)
      _kGlobalArtists[g.id] == null ? g : Genre(g.id, g.label, g.emoji, _kGlobalArtists[g.id]!),
  ];
  int rank(Genre g) {
    final i = _kGlobalOrder.indexOf(g.id);
    return i < 0 ? _kGlobalOrder.length : i;
  }
  ranked.sort((a, b) => rank(a).compareTo(rank(b)));
  return ranked;
}

List<String> popularSeedsFor(Market m) =>
    m == Market.global ? kPopularSeedsGlobal : kPopularSeeds;

/// A genre as this market shows it — its label, and ITS twelve artists.
Genre? genreById(String id, Market m) {
  for (final g in genresFor(m)) {
    if (g.id == id) return g;
  }
  return null;
}

/// The searches a genre's "Best of" playlist is built from. A bare artist name
/// returns that artist's most POPULAR songs — Kailash Kher's and Hariharan's are
/// film romances — so "Best of Devotional" came back full of Bollywood love songs.
/// These are the genre's own words where the catalogue answers to them (bhajan,
/// qawwali, 90s hindi hits, marathi lavani…). Where it does not, the artists ARE
/// the genre and the words are worse than useless: "top pop hits" returned an
/// Assamese song and a Bhojpuri one, "billboard hits" and "workout songs"
/// returned tribute and karaoke acts. Those genres lead with real names. Same list in both apps.
const Map<String, List<String>> kGenreQueries = {
  'bollywood': ['bollywood hits', 'latest hindi songs', 'hindi top 50', 'bollywood dance hits', 'Arijit Singh hits'],
  'punjabi': ['punjabi hits', 'new punjabi songs', 'punjabi party songs', 'Diljit Dosanjh hits', 'AP Dhillon'],
  'romance': ['romantic hindi songs', 'hindi love songs', 'bollywood romantic hits', 'Arijit Singh romantic', 'romantic duets hindi'],
  'pop': ['Taylor Swift', 'The Weeknd', 'Ed Sheeran', 'Dua Lipa', 'Justin Bieber'],
  'hiphop': ['desi hip hop', 'hindi rap songs', 'Divine rap', 'Seedhe Maut', 'gully rap'],
  'nineties': ['90s hindi hits', '90s bollywood romantic', 'Kumar Sanu hits', 'Alka Yagnik Udit Narayan', '90s evergreen hindi'],
  'indie': ['indie hindi songs', 'Prateek Kuhad', 'Anuv Jain', 'indian indie pop', 'The Local Train'],
  'devotional': ['bhajan', 'aarti', 'Hanuman Chalisa', 'Krishna bhajan', 'Shiv bhajan'],
  'sufi': ['sufi songs', 'qawwali', 'Nusrat Fateh Ali Khan qawwali', 'Rahat Fateh Ali Khan sufi', 'Abida Parveen'],
  'dance': ['edm hits', 'party songs hindi', 'bollywood party songs', 'Nucleya', 'Marshmello'],
  'rock': ['Coldplay', 'Linkin Park', 'Imagine Dragons', 'Arctic Monkeys', 'The Local Train'],
  'kpop': ['BTS', 'BLACKPINK', 'TWICE', 'Stray Kids', 'SEVENTEEN'],
  'latin': ['reggaeton', 'Bad Bunny', 'Shakira', 'Karol G', 'Daddy Yankee'],
  'rnb': ['The Weeknd', 'SZA', 'Rihanna', 'Usher', 'Alicia Keys'],
  'tamil': ['tamil hits', 'new tamil songs', 'Anirudh Ravichander hits', 'A.R. Rahman tamil', 'Sid Sriram tamil'],
  'telugu': ['telugu hits', 'new telugu songs', 'Devi Sri Prasad hits', 'Thaman hits', 'telugu melodies'],
  'kannada': ['kannada hits', 'new kannada songs', 'Vijay Prakash kannada', 'kannada melodies', 'Sanjith Hegde'],
  'malayalam': ['malayalam hits', 'new malayalam songs', 'Sushin Shyam', 'malayalam melodies', 'Vineeth Sreenivasan'],
  'bengali': ['bengali hits', 'bangla gaan', 'Anupam Roy', 'rabindra sangeet', 'bengali romantic songs'],
  'marathi': ['marathi hits', 'new marathi songs', 'Ajay-Atul marathi', 'marathi lavani', 'Avadhoot Gupte'],
  'bhojpuri': ['bhojpuri hits', 'new bhojpuri songs', 'Pawan Singh hits', 'Khesari Lal Yadav', 'bhojpuri dj songs'],
  'ghazal': ['ghazal', 'Jagjit Singh ghazal', 'Ghulam Ali ghazal', 'Pankaj Udhas ghazal', 'Mehdi Hassan'],
  'lofi': ['lofi hindi', 'chill hindi songs', 'slowed reverb hindi', 'Prateek Kuhad', 'lofi chill'],
  'workout': ['gym motivation hindi', 'gym songs punjabi', 'Eminem', 'high energy edm', 'Badshah'],
  'classical': ['hindustani classical', 'carnatic music', 'Zakir Hussain tabla', 'Ravi Shankar sitar', 'indian classical instrumental'],
};

/// THE GENRES SOMEBODY'S LISTENING IMPLIES, most-played first.
///
/// A listener who skipped the wizard has picked no genres, so the Recommended
/// row could only ever show them the market's default order — Global Pop
/// first, for somebody who has played nothing but hip-hop all week. This reads
/// the artists they actually played back against the seed lists and ranks the
/// genres those artists belong to.
///
/// Matched against BOTH markets' artists, deliberately: an American playing
/// Divine is listening to hip-hop, and the global hip-hop list has never heard
/// of him. Ties keep the seed order, so the answer is stable from one build to
/// the next.
///
/// Evidence, not a statement — a genre the listener actually PICKED still
/// leads (see the callers). Mirrors the website's genresFromArtists.
List<String> genresFromArtists(Iterable<String> played) {
  final want = {
    for (final a in played)
      if (a.trim().isNotEmpty) a.trim().toLowerCase(),
  };
  if (want.isEmpty) return const [];
  final scored = <({String id, int hits, int at})>[];
  for (var at = 0; at < kGenres.length; at++) {
    final g = kGenres[at];
    final names = {
      for (final a in [...g.artists, ...?_kGlobalArtists[g.id]]) a.toLowerCase(),
    };
    final hits = want.where(names.contains).length;
    if (hits > 0) scored.add((id: g.id, hits: hits, at: at));
  }
  scored.sort((x, y) => x.hits == y.hits ? x.at.compareTo(y.at) : y.hits.compareTo(x.hits));
  return [for (final g in scored) g.id];
}

/// What to search for a genre's playlist: its own terms, else its lead artists.
///
/// A genre carrying a global artist list uses THOSE, not the terms above: the
/// terms are the genre's own words on JioSaavn ("bollywood hits", "gully rap"),
/// which is right for a listener in India and would hand an American a Hindi
/// playlist under an English heading.
List<String> genreQueries(Genre g, Market m) {
  if (m == Market.global && _kGlobalArtists[g.id] != null) return g.artists.take(5).toList();
  return kGenreQueries[g.id] ?? g.artists.take(5).toList();
}

/// THE WIZARD'S STARTING SELECTION WHEN IT IS REOPENED TO EDIT.
///
/// "Update your taste" used to open on an empty picker, so the only way to keep
/// what you already had was to remember it and tick it all again — and a stray
/// Done wiped it. Editing should start from what is already true, so reopening
/// and pressing through changes nothing.
///
/// Two filters, because the saved taste can outlive the seed list above:
///   • a genre id that no longer exists is dropped — nothing would render it,
///     and it would be written straight back on Done;
///   • an artist no longer offered by any KEPT genre is dropped, because the
///     wizard already prunes exactly those on Next. Pre-ticking one would show
///     a selection that silently disappears a screen later.
///
/// Order is preserved so the picker looks the way the listener left it.
/// Mirrored in the website's tasteGenres.ts — keep the two in step.
({List<String> genres, List<String> artists}) tasteForEditing(
    List<String> genres, List<String> artists) {
  final keptGenres = <String>[];
  final seenGenre = <String>{};
  for (final id in genres) {
    if (kGenres.any((g) => g.id == id) && seenGenre.add(id)) keptGenres.add(id);
  }
  // Against EVERY market's artists, not just this one's. A taste picked in
  // Delhi and edited in Toronto must come back ticked as it was left — the
  // global list for a genre is a different twelve, and validating against only
  // that would quietly delete the artists they actually chose.
  final offered = <String>{};
  for (final id in keptGenres) {
    for (final g in kGenres) {
      if (g.id == id) offered.addAll(g.artists);
    }
    offered.addAll(_kGlobalArtists[id] ?? const <String>[]);
  }
  final keptArtists = <String>[];
  final seenArtist = <String>{};
  for (final a in artists) {
    if (offered.contains(a) && seenArtist.add(a)) keptArtists.add(a);
  }
  return (genres: keptGenres, artists: keptArtists);
}
