import { cache } from "react";
import { publicClient } from "./supabase/public";
import { isConfigured, SUPABASE_URL } from "./supabase/env";

export const getSettings = cache(async () => {
  const fallback = {
    connected: false, store_name: "المتجر", logo_url: null as string | null,
    whatsapp_number: null as string | null,
    facebook_url: null as string | null, instagram_url: null as string | null,
  };
  if (!isConfigured) return fallback;
  const { data, error } = await publicClient().from("store_settings").select("*").single();
  if (error || !data) return fallback;
  return {
    ...fallback, ...data, connected: true,
    logo_url: data.logo_path
      ? `${SUPABASE_URL}/storage/v1/object/public/product-images/${data.logo_path}`
      : null,
  };
});
