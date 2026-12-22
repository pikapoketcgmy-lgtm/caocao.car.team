// Price free and available in Malaysia only, as the owner said on 22 December 2026. Only when neither is set yet.
export async function sale({ api, get, report }) {
  const b = report.before, app = b.app.id, rel = (type, id) => ({ data: { type, id } });
  if (b.prices?.length) report.kept = ["price"];
  else {
    const free = (await get(`/v1/apps/${app}/appPricePoints?filter[territory]=MYS&limit=200`) || []).find((p) => Number(p.attributes.customerPrice) === 0);
    if (!free) throw new Error("no free price for Malaysia");
    await api("POST", "/v1/appPriceSchedules", { data: { type: "appPriceSchedules", relationships: { app: rel("apps", app), baseTerritory: rel("territories", "MYS"), manualPrices: { data: [{ type: "appPrices", id: "${free}" }] } } },
      included: [{ type: "appPrices", id: "${free}", attributes: { startDate: null, endDate: null }, relationships: { appPricePoint: rel("appPricePoints", free.id) } }] });
  }
  if (b.countriesSet) report.kept = [...(report.kept || []), "countries"];
  else {
    const all = await get("/v1/territories?limit=200"); if (!all?.some((t) => t.id === "MYS")) throw new Error("no list of countries");
    await api("POST", "/v2/appAvailabilities", { data: { type: "appAvailabilities", attributes: { availableInNewTerritories: false }, relationships: { app: rel("apps", app), territoryAvailabilities: { data: all.map((t) => ({ type: "territoryAvailabilities", id: "${" + t.id + "}" })) } } },
      included: all.map((t) => ({ type: "territoryAvailabilities", id: "${" + t.id + "}", attributes: { available: t.id === "MYS" }, relationships: { territory: rel("territories", t.id) } })) });
  }
}
