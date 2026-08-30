/// The onboarding wizard's picker seed: genres, each with a curated list of
/// popular artists. Mehfil has no catalogue of its own — songs are fetched at
/// runtime by searching JioSaavn for the picked artists/genres — so this is
/// only the list the listener chooses FROM. Broad, Spotify-style coverage,
/// JioSaavn-catalogue-friendly (Indian languages + global pop/hip-hop/EDM/K-pop/
/// Latin/R&B, which JioSaavn carries). Kept in step with the website's copy
/// (lib/tasteGenres.ts) so the two apps offer the same choices.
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

Genre? genreById(String id) {
  for (final g in kGenres) {
    if (g.id == id) return g;
  }
  return null;
}
