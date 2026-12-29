/**
 * Générateur TCX (Training Center XML v2) pour exporter une activité d'aviron indoor
 * RowerRace vers Strava avec courbes complètes (puissance Watts, fréquence cardiaque,
 * cadence SPM, distance, vitesse, calories).
 */
import { RaceTraceSample } from "../models/last-race-trace.model";

export interface StravaTcxBuildInput {
  activityName: string;
  description?: string;
  startedAt: Date;
  elapsedSeconds: number;
  distanceMeters: number;
  calories?: number;
  avgHeartRate?: number;
  maxHeartRate?: number;
  avgPower?: number;
  avgStrokeRate?: number;
  samples: RaceTraceSample[];
}

function escapeXml(raw: string): string {
  return String(raw ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&apos;");
}

function toIsoSeconds(date: Date): string {
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}

export function buildRowingTcxXml(input: StravaTcxBuildInput): string {
  const startedAtMs = Number.isFinite(input.startedAt.getTime())
    ? input.startedAt.getTime()
    : Date.now() - Math.max(0, Math.round(input.elapsedSeconds)) * 1000;
  const startIso = toIsoSeconds(new Date(startedAtMs));
  const totalSec = Math.max(1, Number(input.elapsedSeconds) || 1);
  const totalDist = Math.max(0, Math.round(Number(input.distanceMeters) || 0));
  const totalCal = Math.max(0, Math.round(Number(input.calories) || 0));

  // Trie et assainit les échantillons dans l'ordre chronologique strict
  const sortedSamples = [...(input.samples || [])]
    .filter((s) => s && Number.isFinite(Number(s.t)))
    .sort((a, b) => Number(a.t) - Number(b.t));

  let maxSpeedMs = 0;
  let hrSum = 0;
  let hrCount = 0;
  let maxHr = Math.max(0, Math.round(Number(input.maxHeartRate) || 0));
  let prevDist = 0;

  const trackpointsXml: string[] = [];
  for (const sample of sortedSamples) {
    const tSec = Math.max(0, Number(sample.t) || 0);
    const ptTime = toIsoSeconds(new Date(startedAtMs + Math.round(tSec * 1000)));
    const rawDist = Math.max(prevDist, Math.round(Number(sample.d) || 0));
    prevDist = rawDist;

    const hr = Math.max(0, Math.round(Number(sample.hr) || 0));
    const watts = Math.max(0, Math.round(Number(sample.p) || 0));
    const spm = Math.max(0, Math.min(254, Math.round(Number(sample.spm) || 0)));
    const speedMs = Math.max(0, Number(sample.v) || 0) / 3.6;

    if (speedMs > maxSpeedMs) maxSpeedMs = speedMs;
    if (hr > 0) {
      hrSum += hr;
      hrCount++;
      if (hr > maxHr) maxHr = hr;
    }

    const hrBlock =
      hr > 0
        ? `\n            <HeartRateBpm><Value>${hr}</Value></HeartRateBpm>`
        : "";
    const cadenceBlock = spm > 0 ? `\n            <Cadence>${spm}</Cadence>` : "";
    const tpxFields: string[] = [];
    if (speedMs > 0) {
      tpxFields.push(`<ns3:Speed>${speedMs.toFixed(3)}</ns3:Speed>`);
    }
    if (watts > 0) {
      tpxFields.push(`<ns3:Watts>${watts}</ns3:Watts>`);
    }
    const extBlock =
      tpxFields.length > 0
        ? `\n            <Extensions><ns3:TPX>${tpxFields.join("")}</ns3:TPX></Extensions>`
        : "";

    trackpointsXml.push(
      `          <Trackpoint>\n            <Time>${ptTime}</Time>\n            <DistanceMeters>${rawDist}</DistanceMeters>${hrBlock}${cadenceBlock}${extBlock}\n          </Trackpoint>`
    );
  }

  const avgHr =
    Math.max(0, Math.round(Number(input.avgHeartRate) || 0)) ||
    (hrCount > 0 ? Math.round(hrSum / hrCount) : 0);

  const lapHrXml = [
    avgHr > 0
      ? `        <AverageHeartRateBpm><Value>${avgHr}</Value></AverageHeartRateBpm>`
      : "",
    maxHr > 0
      ? `        <MaximumHeartRateBpm><Value>${maxHr}</Value></MaximumHeartRateBpm>`
      : "",
  ]
    .filter(Boolean)
    .join("\n");

  const avgWatts = Math.max(0, Math.round(Number(input.avgPower) || 0));
  const lxBlock =
    avgWatts > 0
      ? `        <Extensions><ns3:LX><ns3:AvgWatts>${avgWatts}</ns3:AvgWatts></ns3:LX></Extensions>\n`
      : "";

  const notesBlock = input.description
    ? `      <Notes>${escapeXml(input.description)}</Notes>\n`
    : "";

  return `<?xml version="1.0" encoding="UTF-8"?>
<TrainingCenterDatabase
  xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"
  xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2"
  xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <Activities>
    <Activity Sport="Other">
      <Id>${startIso}</Id>
      <Lap StartTime="${startIso}">
        <TotalTimeSeconds>${totalSec.toFixed(1)}</TotalTimeSeconds>
        <DistanceMeters>${totalDist}</DistanceMeters>
        <MaximumSpeed>${maxSpeedMs.toFixed(3)}</MaximumSpeed>
        <Calories>${totalCal}</Calories>
${lapHrXml ? `${lapHrXml}\n` : ""}        <Intensity>Active</Intensity>
        <TriggerMethod>Manual</TriggerMethod>
        <Track>
${trackpointsXml.join("\n")}
        </Track>
${lxBlock}      </Lap>
${notesBlock}      <Creator xsi:type="Device_t">
        <Name>${escapeXml(input.activityName || "RowerRace")}</Name>
      </Creator>
    </Activity>
  </Activities>
</TrainingCenterDatabase>`;
}
