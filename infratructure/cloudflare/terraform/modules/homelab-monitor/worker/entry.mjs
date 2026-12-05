// Appended to monitor.mjs at upload (see ../main.tf), so the Worker is one module. Only Workers
// have cloudflare:email, which is why the tests import monitor.mjs alone.
import { EmailMessage } from "cloudflare:email";

export default createWorker(EmailMessage);
