import Link from "next/link";
import { getSettings } from "@/lib/settings";

const links = [["/men", "رجالي"], ["/women", "حريمي"], ["/kids", "أطفال"]];

export default async function Header() {
  const s = await getSettings();
  return (
    <header className="sticky top-0 z-10 border-b border-line bg-white">
      <div className="mx-auto max-w-5xl px-4">
        <Link href="/" className="flex h-14 items-center gap-2 text-lg font-semibold">
          {s.logo_url && <img src={s.logo_url} alt="" className="h-8 w-8 object-contain" />}
          {s.store_name}
        </Link>
        <nav className="flex gap-6 pb-3 text-muted">
          {links.map(([href, label]) => <Link key={href} href={href}>{label}</Link>)}
        </nav>
      </div>
    </header>
  );
}
