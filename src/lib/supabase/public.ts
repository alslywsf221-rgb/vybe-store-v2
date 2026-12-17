import { createClient } from "@supabase/supabase-js";
import { SUPABASE_URL, SUPABASE_KEY } from "./env";

// Anonymous reads on the server, cached for 60 seconds
export const publicClient = () =>
  createClient(SUPABASE_URL, SUPABASE_KEY, {
    auth: { persistSession: false },
    global: { fetch: (url, init) => fetch(url, { ...init, next: { revalidate: 60 } }) },
  });
