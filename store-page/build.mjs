// Picks the uploaded build for the draft version. Only when none is picked yet. It never sends anything to review.
export async function build({ api, get, report }) {
  const b = report.before, v = b.versions.find((x) => x.versionString === "1.0");
  if (!v || v.appVersionState !== "PREPARE_FOR_SUBMISSION") throw new Error("version 1.0 is not a draft");
  if (v.build) { report.kept = ["build " + v.build]; return; }
  const fit = (await get(`/v1/builds?filter[app]=${b.app.id}&filter[preReleaseVersion.version]=1.0&sort=-uploadedDate&limit=5`) || []).filter((x) => x.attributes.version === "1.1" && x.attributes.processingState === "VALID" && !x.attributes.expired);
  if (fit.length !== 1) throw new Error("build 1.1 not found exactly once");
  if (fit[0].attributes.usesNonExemptEncryption !== false) throw new Error("the encryption question is still open for this build");
  await api("PATCH", `/v1/appStoreVersions/${v.id}/relationships/build`, { data: { type: "builds", id: fit[0].id } });
}
