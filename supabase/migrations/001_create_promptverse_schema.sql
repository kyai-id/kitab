-- ============================================================================
-- PROMPTVERSE 3D - SUPABASE SQL DDL SCHEMA
-- ============================================================================
-- Fitur: Database untuk menampung 10.000+ prompt AI dengan performa optimal
-- Keamanan: Row Level Security (RLS) untuk public submission form
-- ============================================================================

-- 1. ENABLE REQUIRED EXTENSIONS
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pg_trgm"; -- Untuk full-text search yang cepat


-- 2. CREATE ENUM TYPES (IF NOT EXISTS)
-- ============================================================================
DO $$ BEGIN
  CREATE TYPE prompt_category AS ENUM (
    'ai_writing',
    'ai_image',
    'ai_code',
    'ai_music',
    'ai_video',
    'ai_3d',
    'ai_translation',
    'ai_business',
    'ai_education',
    'ai_gaming',
    'ai_design',
    'ai_analysis',
    'other'
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

DO $$ BEGIN
  CREATE TYPE media_type AS ENUM (
    'image',
    'video'
  );
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;


-- 3. DROP EXISTING INDEXES IF THEY EXIST
-- ============================================================================
DROP INDEX IF EXISTS idx_prompts_category;
DROP INDEX IF EXISTS idx_prompts_published;
DROP INDEX IF EXISTS idx_prompts_featured;
DROP INDEX IF EXISTS idx_prompts_created_at;
DROP INDEX IF EXISTS idx_prompts_view_count;
DROP INDEX IF EXISTS idx_prompts_title_search;
DROP INDEX IF EXISTS idx_prompts_description_search;
DROP INDEX IF EXISTS idx_prompts_slug;
DROP INDEX IF EXISTS idx_prompts_published_category;
DROP INDEX IF EXISTS idx_prompts_published_featured;
DROP INDEX IF EXISTS idx_prompt_stats_prompt_id;
DROP INDEX IF EXISTS idx_prompt_stats_viewed_at;
DROP INDEX IF EXISTS idx_prompt_comments_prompt_id;
DROP INDEX IF EXISTS idx_prompt_comments_approved;


-- 4. CREATE MAIN PROMPTS TABLE (IF NOT EXISTS)
-- ============================================================================
CREATE TABLE IF NOT EXISTS prompts (
  -- Primary & Identifiers
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  
  -- Prompt Content
  title VARCHAR(255) NOT NULL,
  slug VARCHAR(255) UNIQUE NOT NULL, -- URL-friendly identifier untuk SEO
  description TEXT,
  prompt_text TEXT NOT NULL,
  category prompt_category NOT NULL DEFAULT 'other',
  
  -- Media
  media_type media_type,
  media_url TEXT, -- URL ke video/gambar di Supabase Storage
  media_thumbnail_url TEXT, -- Thumbnail URL untuk preview
  
  -- Metadata Pengunggah
  uploader_name VARCHAR(100) NOT NULL,
  uploader_tiktok_username VARCHAR(100), -- Username TikTok (tanpa @)
  uploader_tiktok_url VARCHAR(255), -- URL profil TikTok lengkap
  uploader_email VARCHAR(255), -- Email pengunggah (untuk follow-up)
  
  -- Status & Approval
  is_published BOOLEAN DEFAULT FALSE, -- Status publikasi (untuk moderasi)
  is_featured BOOLEAN DEFAULT FALSE, -- Prompt unggulan di halaman utama
  
  -- Timestamps
  created_at TIMESTAMP WITH TIME ZONE DEFAULT TIMEZONE('utc'::text, NOW()),
  updated_at TIMESTAMP WITH TIME ZONE DEFAULT TIMEZONE('utc'::text, NOW()),
  published_at TIMESTAMP WITH TIME ZONE,
  
  -- Stats
  view_count INTEGER DEFAULT 0,
  copy_count INTEGER DEFAULT 0, -- Tracking berapa kali prompt dicopy
  
  -- Constraints
  CONSTRAINT title_not_empty CHECK (LENGTH(TRIM(title)) > 0),
  CONSTRAINT prompt_text_not_empty CHECK (LENGTH(TRIM(prompt_text)) > 0),
  CONSTRAINT slug_not_empty CHECK (LENGTH(TRIM(slug)) > 0)
);

-- Indexes untuk performa query
CREATE INDEX idx_prompts_category ON prompts(category);
CREATE INDEX idx_prompts_published ON prompts(is_published);
CREATE INDEX idx_prompts_featured ON prompts(is_featured);
CREATE INDEX idx_prompts_created_at ON prompts(created_at DESC);
CREATE INDEX idx_prompts_view_count ON prompts(view_count DESC);

-- Full-text search index menggunakan pg_trgm
CREATE INDEX idx_prompts_title_search ON prompts USING gin(title gin_trgm_ops);
CREATE INDEX idx_prompts_description_search ON prompts USING gin(description gin_trgm_ops);
CREATE INDEX idx_prompts_slug ON prompts(slug);

-- Composite index untuk query-query umum
CREATE INDEX idx_prompts_published_category ON prompts(is_published, category);
CREATE INDEX idx_prompts_published_featured ON prompts(is_published, is_featured DESC);


-- 5. CREATE STATS & ANALYTICS TABLE (IF NOT EXISTS)
-- ============================================================================
CREATE TABLE IF NOT EXISTS prompt_stats (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  prompt_id UUID NOT NULL REFERENCES prompts(id) ON DELETE CASCADE,
  
  -- Events tracking
  viewed_at TIMESTAMP WITH TIME ZONE DEFAULT TIMEZONE('utc'::text, NOW()),
  copied_at TIMESTAMP WITH TIME ZONE,
  
  -- User info (anonymous)
  user_ip_hash VARCHAR(255), -- Hash dari IP untuk privacy
  user_agent VARCHAR(500), -- Device/browser info
  
  -- Indexes
  CONSTRAINT prompt_id_not_null CHECK (prompt_id IS NOT NULL)
);

CREATE INDEX idx_prompt_stats_prompt_id ON prompt_stats(prompt_id);
CREATE INDEX idx_prompt_stats_viewed_at ON prompt_stats(viewed_at DESC);


-- 6. CREATE COMMENTS/RATINGS TABLE (IF NOT EXISTS)
-- ============================================================================
CREATE TABLE IF NOT EXISTS prompt_comments (
  id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  prompt_id UUID NOT NULL REFERENCES prompts(id) ON DELETE CASCADE,
  
  author_name VARCHAR(100) NOT NULL,
  author_email VARCHAR(255) NOT NULL,
  
  rating INTEGER CHECK (rating >= 1 AND rating <= 5),
  comment_text TEXT,
  
  is_approved BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT TIMEZONE('utc'::text, NOW()),
  
  CONSTRAINT comment_not_empty CHECK (LENGTH(TRIM(comment_text)) > 0)
);

CREATE INDEX idx_prompt_comments_prompt_id ON prompt_comments(prompt_id);
CREATE INDEX idx_prompt_comments_approved ON prompt_comments(is_approved);


-- 7. ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================================================

-- Enable RLS pada table prompts
ALTER TABLE prompts ENABLE ROW LEVEL SECURITY;

-- Drop existing policies if they exist
DROP POLICY IF EXISTS "public_read_published_prompts" ON prompts;
DROP POLICY IF EXISTS "admin_read_all_prompts" ON prompts;
DROP POLICY IF EXISTS "public_insert_prompts" ON prompts;
DROP POLICY IF EXISTS "uploader_update_own_prompts" ON prompts;
DROP POLICY IF EXISTS "public_increment_view_count" ON prompts;

-- Policy 1: Siapa saja bisa baca prompt yang sudah di-publish
CREATE POLICY "public_read_published_prompts" ON prompts
  FOR SELECT
  USING (is_published = TRUE);

-- Policy 2: Service role / Admin bisa baca semua prompt (untuk admin panel)
CREATE POLICY "admin_read_all_prompts" ON prompts
  FOR SELECT
  USING (auth.jwt() ->> 'role' = 'authenticated' AND auth.jwt() ->> 'is_admin' = 'true');

-- Policy 3: Pengguna anonymous bisa INSERT prompt baru (public submission)
CREATE POLICY "public_insert_prompts" ON prompts
  FOR INSERT
  WITH CHECK (TRUE); -- Siapa saja boleh submit

-- Policy 4: Hanya pengunggah original yang bisa UPDATE prompt mereka sendiri
CREATE POLICY "uploader_update_own_prompts" ON prompts
  FOR UPDATE
  USING (
    COALESCE(uploader_email, '') = COALESCE(auth.jwt() ->> 'email', '')
  );

-- Policy 5: Increment view_count (dari trigger, tidak langsung UPDATE)
CREATE POLICY "public_increment_view_count" ON prompts
  FOR UPDATE
  USING (TRUE)
  WITH CHECK (view_count >= 0); -- Safety check


-- Enable RLS pada table prompt_stats
ALTER TABLE prompt_stats ENABLE ROW LEVEL SECURITY;

-- Drop existing policies
DROP POLICY IF EXISTS "public_insert_stats" ON prompt_stats;
DROP POLICY IF EXISTS "public_read_stats" ON prompt_stats;

-- Policy: Siapa saja bisa INSERT stats (untuk tracking)
CREATE POLICY "public_insert_stats" ON prompt_stats
  FOR INSERT
  WITH CHECK (TRUE);

-- Policy: Siapa saja bisa baca stats (analytics)
CREATE POLICY "public_read_stats" ON prompt_stats
  FOR SELECT
  USING (TRUE);


-- Enable RLS pada table prompt_comments
ALTER TABLE prompt_comments ENABLE ROW LEVEL SECURITY;

-- Drop existing policies
DROP POLICY IF EXISTS "public_read_approved_comments" ON prompt_comments;
DROP POLICY IF EXISTS "public_insert_comments" ON prompt_comments;

-- Policy: Siapa saja bisa baca komentar yang di-approve
CREATE POLICY "public_read_approved_comments" ON prompt_comments
  FOR SELECT
  USING (is_approved = TRUE);

-- Policy: Siapa saja bisa submit komentar
CREATE POLICY "public_insert_comments" ON prompt_comments
  FOR INSERT
  WITH CHECK (TRUE);


-- 8. TRIGGERS UNTUK AUTOMASI
-- ============================================================================

-- Drop existing triggers
DROP TRIGGER IF EXISTS update_prompts_updated_at ON prompts;
DROP TRIGGER IF EXISTS update_comments_updated_at ON prompt_comments;
DROP TRIGGER IF EXISTS generate_slug ON prompts;
DROP TRIGGER IF EXISTS set_published_timestamp ON prompts;

-- Trigger 1: Update timestamp `updated_at` secara otomatis
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = TIMEZONE('utc'::text, NOW());
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_prompts_updated_at
  BEFORE UPDATE ON prompts
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_comments_updated_at
  BEFORE UPDATE ON prompt_comments
  FOR EACH ROW
  EXECUTE FUNCTION update_updated_at_column();


-- Trigger 2: Generate slug otomatis dari title
CREATE OR REPLACE FUNCTION generate_slug_from_title()
RETURNS TRIGGER AS $$
BEGIN
  IF NEW.slug IS NULL OR NEW.slug = '' THEN
    -- Buat slug: lowercase, ganti space dengan dash, hapus karakter spesial
    NEW.slug := LOWER(REGEXP_REPLACE(
      REGEXP_REPLACE(NEW.title, '[^a-zA-Z0-9\s-]', '', 'g'),
      '\s+', '-', 'g'
    ));
    
    -- Tambah UUID suffix untuk unique slug jika ada duplikasi
    IF EXISTS (SELECT 1 FROM prompts WHERE slug = NEW.slug AND id != NEW.id) THEN
      NEW.slug := NEW.slug || '-' || SUBSTRING(NEW.id::text, 1, 8);
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER generate_slug
  BEFORE INSERT ON prompts
  FOR EACH ROW
  EXECUTE FUNCTION generate_slug_from_title();


-- Trigger 3: Set published_at timestamp ketika status published berubah jadi TRUE
CREATE OR REPLACE FUNCTION set_published_at()
RETURNS TRIGGER AS $$
BEGIN
  IF NEW.is_published = TRUE AND OLD.is_published = FALSE THEN
    NEW.published_at = TIMEZONE('utc'::text, NOW());
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER set_published_timestamp
  BEFORE UPDATE ON prompts
  FOR EACH ROW
  EXECUTE FUNCTION set_published_at();


-- 9. HELPFUL VIEWS UNTUK QUERY UMUM
-- ============================================================================

-- Drop existing views
DROP VIEW IF EXISTS trending_prompts;
DROP VIEW IF EXISTS prompts_with_stats;

-- View: Prompts dengan statistik teragregasi
CREATE OR REPLACE VIEW prompts_with_stats AS
SELECT
  p.*,
  COALESCE(s.total_views, 0) as total_views,
  COALESCE(s.total_copies, 0) as total_copies,
  COALESCE(c.total_comments, 0) as total_comments,
  COALESCE(c.avg_rating, 0) as avg_rating
FROM prompts p
LEFT JOIN (
  SELECT prompt_id, COUNT(*) as total_views
  FROM prompt_stats WHERE viewed_at IS NOT NULL
  GROUP BY prompt_id
) s ON p.id = s.prompt_id
LEFT JOIN (
  SELECT prompt_id, COUNT(*) as total_comments, AVG(rating) as avg_rating
  FROM prompt_comments WHERE is_approved = TRUE
  GROUP BY prompt_id
) c ON p.id = c.prompt_id;

-- View: Trending prompts (berdasarkan view & copy dalam 7 hari terakhir)
CREATE OR REPLACE VIEW trending_prompts AS
SELECT
  p.*,
  COUNT(DISTINCT ps.id) as recent_views
FROM prompts p
LEFT JOIN prompt_stats ps ON p.id = ps.prompt_id 
  AND ps.viewed_at > NOW() - INTERVAL '7 days'
WHERE p.is_published = TRUE
GROUP BY p.id
ORDER BY recent_views DESC
LIMIT 50;


-- 10. HELPFUL FUNCTIONS UNTUK APLIKASI
-- ============================================================================

-- Drop existing functions
DROP FUNCTION IF EXISTS increment_prompt_views(UUID);
DROP FUNCTION IF EXISTS increment_prompt_copies(UUID);
DROP FUNCTION IF EXISTS search_prompts(TEXT, prompt_category, INT, INT);

-- Function: Increment view count untuk prompt
CREATE OR REPLACE FUNCTION increment_prompt_views(prompt_id UUID)
RETURNS void AS $$
BEGIN
  UPDATE prompts SET view_count = view_count + 1 WHERE id = prompt_id;
END;
$$ LANGUAGE plpgsql;

-- Function: Increment copy count untuk prompt
CREATE OR REPLACE FUNCTION increment_prompt_copies(prompt_id UUID)
RETURNS void AS $$
BEGIN
  UPDATE prompts SET copy_count = copy_count + 1 WHERE id = prompt_id;
END;
$$ LANGUAGE plpgsql;

-- Function: Search prompts dengan full-text search
CREATE OR REPLACE FUNCTION search_prompts(
  search_query TEXT,
  category_filter prompt_category DEFAULT NULL,
  limit_count INT DEFAULT 20,
  offset_count INT DEFAULT 0
)
RETURNS TABLE (
  id UUID,
  title VARCHAR,
  slug VARCHAR,
  description TEXT,
  prompt_text TEXT,
  category prompt_category,
  media_type media_type,
  media_url TEXT,
  uploader_name VARCHAR,
  uploader_tiktok_username VARCHAR,
  view_count INTEGER,
  copy_count INTEGER,
  created_at TIMESTAMP WITH TIME ZONE,
  relevance FLOAT
) AS $$
BEGIN
  RETURN QUERY
  SELECT
    p.id,
    p.title,
    p.slug,
    p.description,
    p.prompt_text,
    p.category,
    p.media_type,
    p.media_url,
    p.uploader_name,
    p.uploader_tiktok_username,
    p.view_count,
    p.copy_count,
    p.created_at,
    GREATEST(
      SIMILARITY(p.title, search_query),
      SIMILARITY(p.description, search_query)
    )::FLOAT as relevance
  FROM prompts p
  WHERE
    p.is_published = TRUE
    AND (
      p.title % search_query
      OR p.description % search_query
      OR p.prompt_text % search_query
    )
    AND (category_filter IS NULL OR p.category = category_filter)
  ORDER BY relevance DESC, p.view_count DESC
  LIMIT limit_count
  OFFSET offset_count;
END;
$$ LANGUAGE plpgsql;


-- ============================================================================
-- SEED DATA (OPTIONAL) - Uncomment untuk testing
-- ============================================================================
/*
INSERT INTO prompts (
  title, slug, description, prompt_text, category,
  media_type, uploader_name, uploader_tiktok_username,
  is_published
) VALUES (
  'Menulis Blog Post AI-Powered',
  'menulis-blog-post-ai-powered',
  'Prompt untuk membuat blog post berkualitas tinggi menggunakan AI dengan nuansa profesional',
  'Kamu adalah content writer profesional. Tulis blog post tentang [TOPIK] dengan gaya [GAYA_PENULISAN], panjang 1500 kata, dengan 3 subheading dan 1 kesimpulan menarik.',
  'ai_writing',
  'image',
  'Fuad Rizki',
  'fuadrizki_',
  TRUE
);
*/

-- ============================================================================
-- END OF SCHEMA CREATION
-- ============================================================================
