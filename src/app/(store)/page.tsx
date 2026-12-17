import { getSettings } from "@/lib/settings";

export default async function Home() {
  const s = await getSettings();
  return (
    <>
      <h1 className="text-2xl font-semibold">أهلاً بك في {s.store_name}</h1>
      <p role="status" className="mt-4 rounded-lg bg-soft p-4">
        {s.connected ? "تم الاتصال بقاعدة البيانات بنجاح." : "لم يتم الاتصال بقاعدة البيانات. راجع إعدادات Supabase."}
      </p>
    </>
  );
}
