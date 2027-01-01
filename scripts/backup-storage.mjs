import { createClient } from "@supabase/supabase-js";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
const root = process.argv[2] || "backup/storage";
if (!url || !key) throw new Error("Missing Storage backup credentials.");

const supabase = createClient(url, key, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const bucketsResult = await supabase.storage.listBuckets();
if (bucketsResult.error) throw bucketsResult.error;
const manifest = [];

async function walk(bucket, prefix = "") {
  let offset = 0;
  const limit = 100;
  while (true) {
    const { data, error } = await supabase.storage.from(bucket).list(prefix, {
      limit, offset, sortBy: { column: "name", order: "asc" },
    });
    if (error) throw new Error(`List failed for ${bucket}/${prefix}: ${error.message}`);
    for (const item of data || []) {
      const objectPath = prefix ? `${prefix}/${item.name}` : item.name;
      if (item.id === null) {
        await walk(bucket, objectPath);
        continue;
      }
      const { data: blob, error: downloadError } = await supabase.storage.from(bucket).download(objectPath);
      if (downloadError) throw new Error(`Download failed for ${bucket}/${objectPath}: ${downloadError.message}`);
      const target = path.join(root, bucket, ...objectPath.split("/"));
      await mkdir(path.dirname(target), { recursive: true });
      const bytes = Buffer.from(await blob.arrayBuffer());
      await writeFile(target, bytes);
      manifest.push({ bucket, path: objectPath, bytes: bytes.length });
      console.log(`Saved ${bucket}/${objectPath} (${bytes.length} bytes)`);
    }
    if (!data || data.length < limit) break;
    offset += limit;
  }
}
for (const bucket of bucketsResult.data || []) {
  await mkdir(path.join(root, bucket.name), { recursive: true });
  await walk(bucket.name);
}
await writeFile(path.join(root, "storage-manifest.json"), JSON.stringify(manifest, null, 2));
console.log(`Storage backup complete: ${manifest.length} objects.`);
