// Fills in the draft. A field that already holds something else is left alone and noted.
import crypto from "node:crypto"; import fs from "node:fs";
export async function write({ api, get, report, HERE }) {
  const T = (n) => fs.readFileSync(HERE + "text/" + n + ".txt", "utf8").trim(), b = report.before, rel = (type, id) => ({ data: { type, id } });
  const info = b.infos.find((i) => i.state === "PREPARE_FOR_SUBMISSION"), ver = b.versions.find((v) => v.appVersionState === "PREPARE_FOR_SUBMISSION" && v.versionString === "1.0");
  if (!info || !ver) throw new Error("no draft version 1.0");
  const kept = report.kept = [];
  const only = (now, want, where) => Object.fromEntries(Object.entries(want).filter(([k, v]) => { if (now[k] === v) return false; if (now[k] != null && now[k] !== "") { kept.push(where + "." + k); return false; } return true; }));
  const patch = async (type, id, attributes) => Object.keys(attributes).length ? api("PATCH", `/v1/${type}/${id}`, { data: { type, id, attributes } }) : null;

  const it = info.texts.find((x) => x.locale === "en-GB"), vt = ver.texts.find((x) => x.locale === "en-GB"); if (!it || !vt) throw new Error("no English (U.K.) page");
  await patch("appInfoLocalizations", it.id, only(it, { name: T("01-name"), subtitle: T("02-subtitle"), privacyPolicyUrl: "https://caocaocarteam.com/privacy/" }, "info"));
  if (!info.primary && !info.secondary) await api("PATCH", `/v1/appInfos/${info.id}`, { data: { type: "appInfos", id: info.id, relationships: { primaryCategory: rel("appCategories", "TRAVEL"), secondaryCategory: rel("appCategories", "NAVIGATION") } } });
  else kept.push("category");

  const none = ["alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons", "medicalOrTreatmentInformation", "profanityOrCrudeHumor", "sexualContentGraphicAndNudity", "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes", "violenceCartoonOrFantasy", "violenceRealisticProlongedGraphicOrSadistic", "violenceRealistic"];
  const no = ["advertising", "datingAndRelationships", "gambling", "healthOrWellnessTopics", "lootBox", "parentalControls", "ageAssurance", "socialMedia", "unrestrictedWebAccess", "userGeneratedContent"];
  await patch("ageRatingDeclarations", info.age.id, only(info.age, { ...Object.fromEntries(none.map((k) => [k, "NONE"])), ...Object.fromEntries(no.map((k) => [k, false])), messagingAndChat: true, sharedLocation: true }, "age"));

  await patch("appStoreVersionLocalizations", vt.id, only(vt, { description: T("04-description"), keywords: T("05-keywords"), promotionalText: T("03-promotional-text"), supportUrl: "https://caocaocarteam.com/support/", marketingUrl: "https://caocaocarteam.com/" }, "version"));
  // a new version starts on "release by itself after approval": the guide says the owner chooses the day
  await patch("appStoreVersions", ver.id, { ...only(ver, { copyright: "2026 Cao Cao Transport Sdn Bhd" }, "version"), ...(ver.releaseType === "AFTER_APPROVAL" ? { releaseType: "MANUAL" } : {}) });
  if (!ver.review) await api("POST", "/v1/appStoreReviewDetails", { data: { type: "appStoreReviewDetails", attributes: { notes: T("06-review-notes") }, relationships: { appStoreVersion: rel("appStoreVersions", ver.id) } } });
  else if (!ver.review.notes) await patch("appStoreReviewDetails", ver.review.id, { notes: T("06-review-notes") });
  else kept.push("review notes");

  for (const [dir, type] of [["iphone-6.3-inch", "APP_IPHONE_61"], ["iphone-6.9-inch", "APP_IPHONE_67"]]) {
    let set = vt.sets.find((s) => s.type === type);
    if (!set) { const r = await api("POST", "/v1/appScreenshotSets", { data: { type: "appScreenshotSets", attributes: { screenshotDisplayType: type }, relationships: { appStoreVersionLocalization: rel("appStoreVersionLocalizations", vt.id) } } }); if (!r.ok) continue; set = { id: r.j.data.id, pictures: [] }; }
    if (set.pictures.some((p) => !fs.existsSync(HERE + `pictures/${dir}/${p.name}`))) { kept.push("pictures " + dir); continue; }
    const order = [];
    for (const name of fs.readdirSync(HERE + "pictures/" + dir).sort()) {
      const file = fs.readFileSync(HERE + `pictures/${dir}/${name}`), md5 = crypto.createHash("md5").update(file).digest("hex"), have = set.pictures.find((p) => p.name === name && p.sum === md5 && p.state === "COMPLETE");
      if (have) { order.push(have.id); continue; }
      const r = await api("POST", "/v1/appScreenshots", { data: { type: "appScreenshots", attributes: { fileName: name, fileSize: file.length }, relationships: { appScreenshotSet: rel("appScreenshotSets", set.id) } } });
      if (!r.ok) continue;
      const pic = r.j.data; let sent = true;
      for (const o of pic.attributes.uploadOperations) {
        const up = await fetch(o.url, { method: o.method, headers: Object.fromEntries(o.requestHeaders.map((h) => [h.name, h.value])), body: file.subarray(o.offset, o.offset + o.length) });
        console.log("picture part", up.status); if (!up.ok) { sent = false; report.notes.push({ picture: name, part: up.status }); }
      }
      if (sent && (await api("PATCH", "/v1/appScreenshots/" + pic.id, { data: { type: "appScreenshots", id: pic.id, attributes: { uploaded: true, sourceFileChecksum: md5 } } })).ok) order.push(pic.id);
    }
    if (order.length) await api("PATCH", `/v1/appScreenshotSets/${set.id}/relationships/appScreenshots`, { data: order.map((id) => ({ type: "appScreenshots", id })) });
  }
  await new Promise((s) => setTimeout(s, 25000));      // Apple looks at each picture before it counts
}
