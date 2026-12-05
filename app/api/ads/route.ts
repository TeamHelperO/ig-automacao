import { NextRequest, NextResponse } from "next/server";
import { supabaseAdmin } from "@/lib/supabase";
import { getCurrentUser } from "@/lib/supabase-server-auth";
import { ensureAccountAccess } from "@/lib/ownership";
import { tryGetMedia } from "@/lib/instagram";

/**
 * Anúncios que já trouxeram comentário ou conversa pra essa conta
 * (a API do Instagram não lista anúncios — só sabemos deles pelos
 * eventos que chegaram no webhook).
 */
export async function GET(req: NextRequest) {
  const current = await getCurrentUser();
  if (!current) return NextResponse.json({ error: "não autenticado" }, { status: 401 });

  const accountId = req.nextUrl.searchParams.get("account_id");
  if (!accountId) return NextResponse.json({ error: "account_id obrigatório" }, { status: 400 });

  const account = await ensureAccountAccess(accountId, current.authUser.id);
  if (!account) return NextResponse.json({ error: "conta não encontrada" }, { status: 404 });

  const { data, error } = await supabaseAdmin.rpc("ads_seen", { p_account_id: accountId });
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });

  const rows = (data ?? []) as Array<{
    ad_id: string;
    ad_title: string | null;
    media_id: string | null;
    events_count: number;
    last_seen: string;
  }>;

  // miniatura e legenda só dos 20 mais recentes, pra não estourar chamadas
  const enriched = await Promise.all(
    rows.map(async (row, i) => {
      let thumbnail: string | null = null;
      let caption: string | null = null;
      if (i < 20 && row.media_id && account.access_token) {
        const media = await tryGetMedia({ mediaId: row.media_id, accessToken: account.access_token });
        thumbnail = media?.thumbnail_url || media?.media_url || null;
        caption = media?.caption ?? null;
      }
      return { ...row, thumbnail, caption };
    })
  );

  return NextResponse.json({ data: enriched });
}
