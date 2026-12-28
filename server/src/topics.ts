/** What public channels are about. The app has the same ids (channels.dart). */
const WORDS: Record<string, string[]> = {
  travel: ['travel', 'trip', 'trips', 'trek', 'treks', 'tour', 'tourism', 'pahad', 'mountain', 'mountains', 'himalaya', 'goa', 'beach', 'yatra', 'safar', 'road', 'ghumna', 'hotel', 'hotels'],
  food: ['food', 'recipe', 'recipes', 'khana', 'khaana', 'cooking', 'kitchen', 'chef', 'chai', 'coffee', 'street', 'restaurant', 'baking', 'rasoi', 'sweets', 'mithai'],
  photography: ['photo', 'photos', 'photography', 'camera', 'photographer', 'wallpaper', 'wallpapers', 'lens'],
  news: ['news', 'khabar', 'samachar', 'breaking', 'politics', 'headlines', 'updates'],
  sports: ['sports', 'sport', 'cricket', 'ipl', 'football', 'kabaddi', 'hockey', 'tennis', 'match', 'khel'],
  movies: ['movie', 'movies', 'film', 'films', 'bollywood', 'cinema', 'series', 'webseries', 'tv', 'serial', 'trailer', 'kdrama', 'anime'],
  music: ['music', 'song', 'songs', 'gaana', 'gaane', 'sangeet', 'singer', 'band', 'lyrics', 'lofi', 'bhajan'],
  tech: ['tech', 'technology', 'mobile', 'phone', 'android', 'app', 'apps', 'coding', 'programming', 'software', 'ai', 'gadget', 'gadgets', 'computer', 'gaming', 'games', 'game'],
  business: ['business', 'startup', 'startups', 'finance', 'money', 'stock', 'stocks', 'share', 'trading', 'invest', 'investing', 'gst', 'tax', 'accounts', 'marketing', 'paisa', 'dukaan', 'shop', 'kirana', 'deals', 'offers'],
  education: ['education', 'study', 'exam', 'exams', 'jobs', 'job', 'ssc', 'upsc', 'neet', 'jee', 'school', 'college', 'learn', 'english', 'padhai', 'gk', 'science', 'books', 'maths'],
  health: ['health', 'fitness', 'gym', 'yoga', 'workout', 'diet', 'doctor', 'ayurveda', 'wellness', 'sehat', 'running'],
  comedy: ['comedy', 'funny', 'jokes', 'joke', 'meme', 'memes', 'chutkule', 'fun', 'mazaak'],
  faith: ['bhakti', 'mandir', 'temple', 'spiritual', 'gita', 'quran', 'bible', 'gurbani', 'ram', 'krishna', 'shiv', 'prayer', 'satsang', 'dharma', 'islamic'],
  style: ['fashion', 'style', 'beauty', 'makeup', 'saree', 'jewellery', 'mehndi', 'design', 'decor', 'art', 'craft'],
};

export const isTopic = (t: unknown): t is string => typeof t === 'string' && Object.hasOwn(WORDS, t);

/** The topic a name and description speak of. '' when they don't say. The name counts double. */
export function topicOf(name: string, description = '') {
  const count = (s: string, w: string[]) => {
    const has = new Set(s.toLowerCase().split(/[^a-z0-9]+/));
    return w.filter((x) => has.has(x)).length;
  };
  let best = '';
  let most = 0;
  for (const [t, w] of Object.entries(WORDS)) {
    const n = count(name, w) * 2 + count(description, w);
    if (n > most) [best, most] = [t, n];
  }
  return best;
}
