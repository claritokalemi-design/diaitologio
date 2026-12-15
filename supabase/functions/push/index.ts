// Supabase Edge Function «push»: στέλνει ειδοποίηση στο κινητό του πελάτη όταν η Κλαρίτα του γράφει.
// Δεν στέλνει ΠΟΤΕ το κείμενο του μηνύματος — μόνο «Νέο μήνυμα από την Κλαρίτα».
// Τα κλειδιά (VAPID) φτιάχνονται μόνα τους την πρώτη φορά και μένουν στον πίνακα portal_secrets.
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, authorization, apikey, x-client-info", "Access-Control-Allow-Methods": "GET, POST, OPTIONS" };
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });

async function sec(k: string): Promise<string | null> {
  const { data } = await sb.from("portal_secrets").select("v").eq("k", k).maybeSingle();
  return data?.v ?? null;
}
async function keys() {
  let pub = await sec("vapid_pub"), prv = await sec("vapid_prv");
  if(!pub || !prv){
    const k = webpush.generateVAPIDKeys();
    await sb.from("portal_secrets").upsert([{ k: "vapid_pub", v: k.publicKey }, { k: "vapid_prv", v: k.privateKey }], { onConflict: "k", ignoreDuplicates: true });
    pub = await sec("vapid_pub"); prv = await sec("vapid_prv");
  }
  return { pub: pub!, prv: prv! };
}

Deno.serve(async req => {
  if(req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try{
    const { pub, prv } = await keys();
    if(req.method === "GET") return json({ key: pub });
    const secret = await sec("push");
    if(!secret || req.headers.get("x-push-secret") !== secret) return json({ error: "forbidden" }, 403);
    const { client_id } = await req.json();
    const { data: c } = await sb.from("portal_clients").select("uid").eq("client_id", client_id).maybeSingle();
    if(!c) return json({ sent: 0 });
    const { data: subs } = await sb.from("portal_push").select("endpoint, sub").eq("uid", c.uid);
    webpush.setVapidDetails("mailto:klaritakalemi.diet@gmail.com", pub, prv);
    const payload = JSON.stringify({ title: "Klarita's Coaching", body: "💬 Νέο μήνυμα από την Κλαρίτα", url: "./#chat", tag: "msg" });
    let sent = 0;
    for(const s of subs ?? []){
      try{ await webpush.sendNotification(s.sub, payload, { TTL: 86400, urgency: "normal" }); sent++; }
      catch(e){ const st = (e as { statusCode?: number }).statusCode; if(st === 404 || st === 410) await sb.from("portal_push").delete().eq("endpoint", s.endpoint); }
    }
    return json({ sent });
  }catch(e){ return json({ error: String(e) }, 500); }
});
