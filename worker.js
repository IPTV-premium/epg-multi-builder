// Worker du EPG public (les 11 sources publiques seules, sans la payante).
// Deploye sous le nom `m`.
//
//   https://m.epglive.workers.dev/1.gz
//
// Voir worker-common.js pour la logique (R2 puis repli GitHub).

import { createWorker } from "./worker-common.js";

export default createWorker({
  objectKey: "merged_epg.xml.gz",
  label: "EPG public",
});
