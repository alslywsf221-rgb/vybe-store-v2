import { getSettings } from "@/lib/settings";

export default async function Footer() {
  const s = await getSettings();
  return (
    <>
      <footer className="border-t border-line px-4 pt-6 pb-24 text-center text-sm text-muted">
        <div className="mb-2 flex justify-center gap-6">
          {s.facebook_url && <a href={s.facebook_url} target="_blank" rel="noreferrer">فيسبوك</a>}
          {s.instagram_url && <a href={s.instagram_url} target="_blank" rel="noreferrer">إنستجرام</a>}
        </div>
        <p>{s.store_name}</p>
      </footer>
      {s.whatsapp_number && (
        <a href={`https://wa.me/${s.whatsapp_number}`} target="_blank" rel="noreferrer"
          className="fixed bottom-4 left-4 rounded-full bg-[#146c43] px-5 py-3 font-semibold text-white shadow-lg">
          واتساب
        </a>
      )}
    </>
  );
}
