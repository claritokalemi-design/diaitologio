/**
 * Ειδοποίηση στο Gmail για νέα μηνύματα πελατών (app.klaritakalemi.com).
 * Τρέχει στο script.google.com με τον λογαριασμό klaritakalemi.diet@gmail.com.
 * Βλέπει ΜΟΝΟ όνομα πελάτη + πλήθος αδιάβαστων — ποτέ το κείμενο των μηνυμάτων.
 *
 * Ρύθμιση (μία φορά):
 * 1. Επικόλλησε όλο αυτό το αρχείο στο Code.gs.
 * 2. Στη γραμμή SECRET βάλε το «Μυστικό κλειδί» που έβγαλε το SQL στο Supabase.
 * 3. Πάτα ▶ Run στη συνάρτηση setup και δώσε άδεια (Allow).
 *    Από εκεί και πέρα ελέγχει μόνο του κάθε 5 λεπτά.
 */
const SUPABASE_URL = "https://wzrrohbdghzodolllzfa.supabase.co";
const SUPABASE_KEY = "sb_publishable_g2IUcMe1smY9QT4zVuGImQ_AHuBdEfV";
const SECRET = "ΒΑΛΕ_ΕΔΩ_ΤΟ_ΜΥΣΤΙΚΟ_ΚΛΕΙΔΙ";
const TO = "klaritakalemi.diet@gmail.com";
const APP = "https://app.klaritakalemi.com/#/pelates";

function setup(){
  ScriptApp.getProjectTriggers().forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger("checkMessages").timeBased().everyMinutes(5).create();
  checkMessages();
}

function checkMessages(){
  const res = UrlFetchApp.fetch(SUPABASE_URL + "/rest/v1/rpc/portal_unread_digest", {
    method: "post", contentType: "application/json", muteHttpExceptions: true,
    headers: { apikey: SUPABASE_KEY },
    payload: JSON.stringify({ secret: SECRET })
  });
  if(res.getResponseCode() !== 200){ console.log("Σφάλμα " + res.getResponseCode() + ": " + res.getContentText()); return; }
  const rows = JSON.parse(res.getContentText() || "[]");
  const props = PropertiesService.getScriptProperties(), seen = JSON.parse(props.getProperty("seen") || "{}"), now = Date.now();
  const fresh = rows.filter(r => {
    const last = seen[r.name] || { newest: "", sent: 0 };
    return r.newest > last.newest && now - last.sent > 60 * 60 * 1000; // το πολύ ένα email ανά πελάτη την ώρα
  });
  rows.forEach(r => { if(!seen[r.name]) seen[r.name] = { newest: "", sent: 0 }; });
  if(fresh.length){
    const lines = fresh.map(r => "• " + r.name + ": " + r.unread + (r.unread === 1 ? " νέο μήνυμα" : " νέα μηνύματα"));
    MailApp.sendEmail({
      to: TO,
      subject: "Νέο μήνυμα από " + fresh.map(r => r.name).join(", "),
      body: lines.join("\n") + "\n\nΆνοιξε το Διαιτολογικό γραφείο για να τα διαβάσεις:\n" + APP + "\n\n(Αυτόματη ειδοποίηση — δεν περιέχει το κείμενο των μηνυμάτων.)",
      name: "Διαιτολογικό γραφείο"
    });
    fresh.forEach(r => { seen[r.name] = { newest: r.newest, sent: now }; });
  }
  // όσοι δεν έχουν πια αδιάβαστα: καθάρισμα, ώστε το επόμενο νέο μήνυμα να ειδοποιήσει αμέσως
  Object.keys(seen).forEach(n => { if(!rows.some(r => r.name === n)) delete seen[n]; });
  props.setProperty("seen", JSON.stringify(seen));
}
