-- ==============================================================================
-- SECURITY PATCH: FEED COMMENTS TABLE GRANTS FOR ANON & AUTHENTICATED
-- Tarikh : 2026-11-29
-- Fail   : 20261129_feed_comments_table_grants.sql
-- ==============================================================================

-- Ralat 42501 "permission denied for table feed_comments" = role tiada GRANT asas
-- (RLS hanya berfungsi selepas GRANT wujud).
GRANT USAGE ON SCHEMA public TO anon, authenticated;

GRANT SELECT ON public.feed_comments TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.feed_comments TO authenticated;

-- Polisi delete merujuk feed_posts & businesses; pastikan boleh dibaca
GRANT SELECT ON public.feed_posts TO anon, authenticated;
GRANT SELECT ON public.businesses TO anon, authenticated;

-- Pastikan fungsi RPC boleh dipanggil
GRANT EXECUTE ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_feed_comment_cascade(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';
