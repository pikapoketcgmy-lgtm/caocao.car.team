// Sends version 1.0 with build 1.1 to Apple's review, on the owner's yes of 28 December 2026. Release stays manual.
// Stops at the first thing Apple refuses; what Apple says goes into the sealed report.
export async function send({ api, get, report }) {
  const b = report.before, v = b.versions.find((x) => x.versionString === "1.0"), rel = (type, id) => ({ data: { type, id } });
  if (!v || v.appVersionState !== "PREPARE_FOR_SUBMISSION" || v.build !== "1.1") throw new Error("version 1.0 is not a draft with build 1.1");
  if (v.releaseType !== "MANUAL") throw new Error("release is not manual");
  const all = await get(`/v1/reviewSubmissions?filter[app]=${b.app.id}&filter[platform]=IOS&limit=20`);
  if (!all) throw new Error("could not see earlier submissions");
  const live = all.filter((x) => x.attributes.state !== "COMPLETE");
  if (live.some((x) => x.attributes.state !== "READY_FOR_REVIEW") || live.length > 1) throw new Error("something is already with Apple");
  let s = live[0];
  if (!s) { const r = await api("POST", "/v1/reviewSubmissions", { data: { type: "reviewSubmissions", attributes: { platform: "IOS" }, relationships: { app: rel("apps", b.app.id) } } }); if (!r.ok) return; s = r.j.data; }
  let items = await get(`/v1/reviewSubmissions/${s.id}/items?include=appStoreVersion&limit=20`) || [];
  if (!items.length) { const r = await api("POST", "/v1/reviewSubmissionItems", { data: { type: "reviewSubmissionItems", relationships: { reviewSubmission: rel("reviewSubmissions", s.id), appStoreVersion: rel("appStoreVersions", v.id) } } }); if (!r.ok) return; }
  items = await get(`/v1/reviewSubmissions/${s.id}/items?include=appStoreVersion&limit=20`) || [];
  if (items.length !== 1 || items[0].relationships?.appStoreVersion?.data?.id !== v.id) throw new Error("the submission does not hold just version 1.0");
  const r = await api("PATCH", `/v1/reviewSubmissions/${s.id}`, { data: { type: "reviewSubmissions", id: s.id, attributes: { submitted: true } } });
  report.sent = { ok: r.ok, state: r.j?.data?.attributes?.state, when: r.j?.data?.attributes?.submittedDate };
}
