import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { SUPABASE_URL, SUPABASE_KEY, isConfigured } from "@/lib/supabase/env";

// Keeps /admin private. Database rules (RLS) are the second lock.
export async function proxy(request: NextRequest) {
  const home = () => NextResponse.redirect(new URL("/", request.url));
  if (!isConfigured) return home();

  let response = NextResponse.next({ request });
  const supabase = createServerClient(SUPABASE_URL, SUPABASE_KEY, {
    cookies: {
      getAll: () => request.cookies.getAll(),
      setAll: (list) => {
        list.forEach(({ name, value }) => request.cookies.set(name, value));
        response = NextResponse.next({ request });
        list.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
      },
    },
  });
  const { data: { user } } = await supabase.auth.getUser();
  if (request.nextUrl.pathname === "/admin/login") return response;
  if (!user) return home();
  const { data } = await supabase.from("admins").select("user_id").eq("user_id", user.id).maybeSingle();
  return data ? response : home();
}
export const config = { matcher: ["/admin/:path*"] };
