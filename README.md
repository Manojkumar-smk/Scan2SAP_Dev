# ✅ TODO List — watsapp-ocr-sap (Production Ready)

This TODO list tracks all remaining work required to make the project enterprise-grade and deployable on SAP BTP.

---

## 1) WhatsApp Integration (Cloud Foundry)
- [ ] Implement Meta webhook **GET verification** (`hub.challenge`)
- [ ] Implement webhook **POST receiver**
- [ ] Implement WhatsApp **media download** (media-id → media URL → file download)
- [ ] Implement outbound WhatsApp reply via Meta Graph API
- [ ] Add message templates:
  - [ ] “✅ Invoice received. Processing…”
  - [ ] “✅ GRIR status result” message format

---

## 2) Security (Enterprise Mandatory)

### WhatsApp Webhook Security
- [ ] Implement `X-Hub-Signature-256` verification (HMAC SHA256 with Meta App Secret)
- [ ] Add **idempotency** (store processed `message_id` in Redis with TTL 24h)
- [ ] Add **replay attack protection** (validate timestamp, reject old messages)
- [ ] Add **rate limiting** per sender (Redis-based)

### Internal Service Security
- [ ] OCR service: internal-only access + `X-API-Key` header validation
- [ ] Redis: password enabled + internal only service (ClusterIP)
- [ ] CAP GRIR service: JWT/XSUAA guard OR internal API key validation
- [ ] Secrets handling:
  - [ ] Kyma Secrets for Redis/OCR secrets
  - [ ] CF env vars / service bindings for CAP/HANA
  - [ ] remove any hardcoded secrets from repo

---

## 3) Redis Queue (Kyma Self-hosted)
- [ ] Deploy Redis in Kyma (Bitnami Helm chart)
- [ ] Configure Redis persistence (PVC 1–2GB) *(recommended)*
- [ ] Create Kyma Secret for Redis password
- [ ] Add NetworkPolicy: only worker can access Redis
- [ ] Implement queue framework:
  - [ ] Python RQ / Celery OR Node BullMQ
- [ ] Implement retry & failure strategy:
  - [ ] max retries = 3
  - [ ] exponential backoff
  - [ ] dead-letter queue / failed jobs handling

---

## 4) OCR Service (Kyma Microservice — 3 Tier Pipeline)
- [ ] Build FastAPI OCR microservice with endpoint:
  - [ ] `POST /ocr/extract`
- [ ] Implement **Level 1**: PDF text extract (PyMuPDF / pdfplumber)
- [ ] Implement **Level 2**: OpenCV preprocessing + Tesseract OCR
  - [ ] deskew
  - [ ] denoise
  - [ ] thresholding
  - [ ] resize
- [ ] Implement **Level 3**: Paid OCR adapter (optional, disabled by default)
- [ ] Extract and return:
  - [ ] invoice no
  - [ ] vendor name
  - [ ] confidence score
  - [ ] method used (L1/L2/L3)
- [ ] Add OCR confidence scoring + fallback policy

---

## 5) SAP Integration (CAPM + HANA Cloud)
- [ ] Create CAPM module: `sap-grir-service`
- [ ] Create HANA views:
  - [ ] `VW_VENDOR_MASTER` (vendor name → vendor code)
  - [ ] `VW_GRIR_STATUS` (vendor code + invoice ref → GRIR status)
- [ ] Implement CAP endpoint:
  - [ ] `GET /api/grir/status?vendorName=&invoice=`
- [ ] Add normalization + search strategy:
  - [ ] exact match
  - [ ] normalized match
  - [ ] fuzzy LIKE fallback (Top 5)
- [ ] Ensure queries are parameterized (SQL injection safe)

---

## 6) Worker Orchestration (Async)
- [ ] Webhook enqueues job into Redis
- [ ] Worker consumes and runs:
  - [ ] media download
  - [ ] call OCR service
  - [ ] call CAP GRIR service
  - [ ] send WhatsApp response
- [ ] Add hybrid flow (performance optimization):
  - [ ] if OCR completes within 2 seconds → send final reply directly
  - [ ] else send “Processing…” and queue job
- [ ] Add robust error flow:
  - [ ] OCR failed → send proper error message
  - [ ] Vendor not found → send vendor match error
  - [ ] GRIR not found → send invoice not found message

---

## 7) HANA Cloud Logging & Audit (Low Memory)
- [ ] Create minimal log table: `WA_OCR_LOG`
- [ ] Insert logs for each stage:
  - [ ] request received
  - [ ] OCR completed
  - [ ] vendor mapped
  - [ ] SAP queried
  - [ ] reply sent
- [ ] Store only minimal data:
  - [ ] sender hash only (no phone number)
  - [ ] vendor name short only
  - [ ] avoid storing full raw OCR text / PDF files

---

## 8) SAP UI5 Admin Dashboard
- [ ] UI5 Admin dashboard app to monitor logs and analytics
- [ ] Pages:
  - [ ] KPI Overview (tiles + charts)
  - [ ] Logs list (filter/search/export)
  - [ ] Detail page (full trace timeline)
- [ ] Role-based UI:
  - [ ] Admin (retry + actions)
  - [ ] Viewer (read-only)
- [ ] Integration:
  - [ ] consume CAP OData V4 service

---

## 9) Deployment Readiness
### Cloud Foundry
- [ ] `manifest.yml` for:
  - [ ] WhatsApp webhook service
  - [ ] worker service
  - [ ] CAP GRIR service
- [ ] Bind HANA Cloud services correctly
- [ ] Configure env vars + destinations

### Kyma
- [ ] Helm chart / YAML for:
  - [ ] OCR service
  - [ ] Redis service
- [ ] Autoscaling policies
- [ ] Internal-only network exposure

---

## 10) Monitoring & Support
- [ ] `/health` endpoint for all services
- [ ] structured JSON logging
- [ ] metrics:
  - [ ] avg OCR processing time
  - [ ] OCR success %
  - [ ] SAP match success %
  - [ ] queue length
- [ ] create `docs/runbook.md` with troubleshooting steps

---
