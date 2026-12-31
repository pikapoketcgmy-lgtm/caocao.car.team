// Releases the approved version 1.0 (build 1.1) in Malaysia only, on the owner's word of 31 December 2026.
export async function release({ api, report }) {
  const b = report.before, v = b.versions.find((x) => x.versionString === "1.0");
  if (!v || v.appVersionState !== "PENDING_DEVELOPER_RELEASE" || v.build !== "1.1") throw new Error("version 1.0 with build 1.1 is not waiting for release");
  if (b.open?.length !== 1 || b.open[0].where !== "MYS" || b.newOnes !== false) throw new Error("not open in Malaysia only");
  if (b.base !== "MYS" || !b.prices?.some((x) => x.type === "appPricePoints") || b.prices.some((x) => x.type === "appPricePoints" && Number(x.price) !== 0)) throw new Error("not free");
  const r = await api("POST", "/v1/appStoreVersionReleaseRequests", { data: { type: "appStoreVersionReleaseRequests", relationships: { appStoreVersion: { data: { type: "appStoreVersions", id: v.id } } } } });
  report.released = { ok: r.ok, status: r.status };
}
