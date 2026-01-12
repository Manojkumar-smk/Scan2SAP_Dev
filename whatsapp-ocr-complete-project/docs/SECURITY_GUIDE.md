# 🔒 Security Implementation Guide

## 📋 Overview

This document describes the comprehensive security measures implemented across the WhatsApp invoice processing system.

---

## 🎯 Security Architecture

```
┌──────────────────────────────────────────────────────────────────┐
│                         WhatsApp User                            │
└────────────────────────────┬─────────────────────────────────────┘
                             │ HTTPS
                             │ Signature Verified (HMAC-SHA256)
                             ▼
┌──────────────────────────────────────────────────────────────────┐
│                    Webhook Service (PUBLIC)                      │
│                                                                  │
│  ✓ Signature Verification (X-Hub-Signature-256)                │
│  ✓ Rate Limiting (Redis)                                        │
│  ✓ Idempotency Check                                           │
│  ✓ Input Validation                                            │
│  ✓ Timestamp Validation                                        │
│  ✓ Audit Logging                                               │
└────────────────────────────┬─────────────────────────────────────┘
                             │
                             ▼
┌──────────────────────────────────────────────────────────────────┐
│                      Redis Queue (SECURED)                       │
│                                                                  │
│  ✓ Password Protected                                           │
│  ✓ TLS Support                                                  │
│  ✓ Internal Network Only                                        │
│  ✓ Hashed Phone Numbers                                         │
└────────────────────────────┬─────────────────────────────────────┘
                             │
                             ▼
┌──────────────────────────────────────────────────────────────────┐
│                      Worker Service                              │
│                                                                  │
│  ✓ Idempotency Locking                                          │
│  ✓ API Key Authentication (to services)                         │
│  ✓ Sanitized Logging                                           │
└──────────────┬──────────────────────┬──────────────────────────┘
               │                      │
               ▼                      ▼
    ┌──────────────────┐    ┌──────────────────┐
    │  OCR Service     │    │  CAP Service     │
    │  (INTERNAL)      │    │  (INTERNAL)      │
    │                  │    │                  │
    │  ✓ API Key Auth  │    │  ✓ API Key Auth  │
    │  ✓ File Validate │    │  ✓ Input Valid   │
    │  ✓ Size Limits   │    │  ✓ SQL Parameterized│
    │  ✓ Temp Cleanup  │    │  ✓ Rate Limiting │
    └──────────────────┘    └──────────────────┘
                                     │
                                     ▼
                            ┌──────────────────┐
                            │  HANA Cloud      │
                            │  (SECURED)       │
                            │                  │
                            │  ✓ Least Privilege│
                            │  ✓ Audit Tables  │
                            └──────────────────┘
```

---

## 🔐 Security Features Implemented

### 1. WhatsApp Webhook Security

#### A. Signature Verification (HMAC-SHA256)
**Purpose:** Verify that requests actually come from Meta/WhatsApp

**Implementation:**
```python
from security_utils import SignatureVerifier

verifier = SignatureVerifier(META_APP_SECRET)
is_valid = verifier.verify_signature(
    payload=raw_request_body,
    signature_header=request.headers.get('X-Hub-Signature-256')
)
```

**How it works:**
1. Meta signs each webhook request with HMAC-SHA256
2. Signature is sent in `X-Hub-Signature-256` header
3. We compute expected signature using shared `META_APP_SECRET`
4. Compare using constant-time comparison (prevents timing attacks)

**Why constant-time?**
```python
# ❌ BAD: Vulnerable to timing attacks
if computed_signature == provided_signature:
    return True

# ✅ GOOD: Constant-time comparison
return hmac.compare_digest(computed_signature, provided_signature)
```

#### B. Replay Attack Protection
**Purpose:** Prevent attackers from replaying old valid requests

**Implementation:**
```python
# Store processed message IDs in Redis with TTL
idempotency.mark_processed(message_id, job_id)

# Check before processing
if idempotency.is_processed(message_id):
    return "Already processed"
```

**Features:**
- Message IDs stored in Redis with 24-hour TTL
- Automatic expiry prevents memory bloat
- Combined with timestamp validation (5-minute tolerance)

#### C. Rate Limiting
**Purpose:** Prevent abuse and DoS attacks

**Implementation:**
```python
# Per-sender rate limit (30 req/min)
sender_allowed, count = rate_limiter.check_sender_rate_limit(phone)

# Per-IP rate limit (100 req/min)
ip_allowed, count = rate_limiter.check_ip_rate_limit(ip_address)
```

**Features:**
- Redis-based sliding window
- Separate limits for IP and sender
- Returns 429 when exceeded
- User-friendly error messages

#### D. Input Validation
**Purpose:** Prevent malicious inputs and ensure data quality

**Validations:**
- ✅ Phone number format
- ✅ MIME type (PDF, JPG, PNG only)
- ✅ File size (< 10MB)
- ✅ Timestamp within tolerance
- ✅ Message type (document only)

#### E. Audit Logging
**Purpose:** Track security events for compliance

**Events logged:**
```json
{
  "timestamp": "2024-01-15T10:30:00Z",
  "event_type": "message_received",
  "message_id": "msg_123",
  "sender_hash": "a1b2c3d4...",
  "status": "passed",
  "details": {...}
}
```

**Logged events:**
- Message received
- Security checks (pass/fail)
- Rate limit hits
- Job enqueued
- Errors

---

### 2. Redis Queue Security

#### A. Secure Access
```bash
# Password protected
REDIS_PASSWORD=strong_password_here

# TLS support
REDIS_USE_TLS=true
```

#### B. Data Privacy
```python
# Hash phone numbers before storing
from_phone_hash = hash_phone_number(phone)

job_data = {
    'from_phone_hash': from_phone_hash,  # Hashed
    # 'from_phone': phone  # ❌ Don't store plain
}
```

#### C. Job Payload Hardening
- Phone numbers hashed
- No sensitive data in payload
- Encrypted if needed (future enhancement)

---

### 3. OCR Service Security

#### A. API Key Authentication
```python
@app.middleware("http")
async def security_middleware(request: Request, call_next):
    api_key = request.headers.get('X-API-Key')
    
    if not hmac.compare_digest(api_key, OCR_SERVICE_API_KEY):
        return JSONResponse(status_code=401, content={'error': 'Unauthorized'})
```

**Features:**
- Required on all endpoints (except /health)
- Constant-time comparison
- No auth bypass possible

#### B. Network Isolation
```yaml
# Kyma NetworkPolicy
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
spec:
  podSelector:
    matchLabels:
      app: ocr
  policyTypes:
  - Ingress
  ingress:
  - from:
    - podSelector:
        matchLabels:
          app: webhook  # Only webhook can access
    - podSelector:
        matchLabels:
          app: worker   # Only worker can access
```

**Result:** OCR service is **NOT** publicly accessible

#### C. Input Validation
```python
# File type check
allowed_extensions = ['.pdf', '.jpg', '.jpeg', '.png']

# File size limit
MAX_FILE_SIZE = 10MB

# MIME type check
allowed_mimes = ['application/pdf', 'image/jpeg', 'image/png']

# Filename sanitization
safe_filename = os.path.basename(filename)
```

#### D. Temp File Cleanup
```python
temp_path = None
try:
    # Create temp file
    with tempfile.NamedTemporaryFile(delete=False) as f:
        temp_path = f.name
        f.write(content)
    
    # Process OCR
    result = process_ocr(temp_path)
    
finally:
    # ALWAYS clean up, even on error
    if temp_path and os.path.exists(temp_path):
        os.unlink(temp_path)
```

#### E. Sanitized Logging
```python
# ❌ BAD: Logs full invoice text
logger.info(f"OCR result: {full_text}")

# ✅ GOOD: Logs excerpt only
logger.info(f"OCR result: {full_text[:100]}...[truncated]")
```

---

### 4. CAP Service Security

#### A. API Key Authentication
```javascript
const apiKey = req.headers['x-api-key'];

// Constant-time comparison
const isValid = crypto.timingSafeEqual(
    Buffer.from(apiKey),
    Buffer.from(SAP_GRIR_SERVICE_API_KEY)
);
```

#### B. Input Validation
```javascript
// Validate vendor name
if (vendorName.length > MAX_VENDOR_NAME_LENGTH) {
    return error(400, 'Vendor name too long');
}

// Check for SQL injection
if (containsSQLInjection(vendorName)) {
    return error(400, 'Invalid characters in vendor name');
}
```

**SQL Injection Prevention:**
```javascript
// Patterns detected:
// - SQL keywords (SELECT, DROP, etc.)
// - Comment markers (--, /*, */)
// - Quote manipulation (' OR '1'='1)
```

#### C. Parameterized Queries ONLY
```javascript
// ✅ GOOD: Parameterized
const result = await db.run(
    SELECT.from(VendorMaster)
        .where({ VENDOR_NAME_NORM: vendorName })
);

// ❌ BAD: String concatenation
const query = `SELECT * FROM VendorMaster WHERE NAME='${vendorName}'`;
```

#### D. Least Privilege Database Access
```sql
-- Grant only SELECT on views
GRANT SELECT ON VW_VENDOR_MASTER TO CAP_SERVICE_USER;
GRANT SELECT ON VW_GRIR_STATUS TO CAP_SERVICE_USER;

-- NO DELETE, UPDATE, or INSERT on business tables
-- REVOKE ALL OTHER PRIVILEGES
```

---

### 5. Worker Security

#### A. Idempotency Locking
```python
# Acquire lock before processing
lock_acquired = idempotency.acquire_lock(message_id, ttl=300)

if not lock_acquired:
    logger.warning("Lock not acquired")
    return {'status': 'skipped'}

try:
    # Process job
    ...
finally:
    # Always release lock
    idempotency.release_lock(message_id)
```

**Prevents:**
- Duplicate processing if multiple workers pick up same job
- Race conditions
- Deadlocks (TTL-based expiry)

#### B. Authenticated Service Calls
```python
# OCR service call with API key
headers = {'X-API-Key': OCR_SERVICE_API_KEY}
response = requests.post(ocr_url, files=files, headers=headers)

# CAP service call with API key
headers = {'X-API-Key': SAP_GRIR_SERVICE_API_KEY}
response = requests.post(cap_url, json=data, headers=headers)
```

---

## 📝 Secrets Management

### Development
```bash
# Copy template
cp .env.security.template .env

# Edit with your secrets
nano .env

# NEVER commit .env file
echo ".env" >> .gitignore
```

### Cloud Foundry
```yaml
# manifest.yml
applications:
- name: webhook-service
  env:
    # Public config
    RATE_LIMIT_PER_SENDER: 30
  services:
    - webhook-secrets  # Bind secret service
```

```bash
# Create user-provided service for secrets
cf cups webhook-secrets -p credentials.json

# credentials.json
{
  "META_APP_SECRET": "your_secret",
  "WHATSAPP_VERIFY_TOKEN": "your_token",
  ...
}
```

### Kubernetes/Kyma
```yaml
# secrets.yaml
apiVersion: v1
kind: Secret
metadata:
  name: whatsapp-secrets
type: Opaque
stringData:
  META_APP_SECRET: "your_secret"
  WHATSAPP_VERIFY_TOKEN: "your_token"
```

```bash
# Apply secrets
kubectl apply -f secrets.yaml

# Reference in deployment
envFrom:
- secretRef:
    name: whatsapp-secrets
```

---

## 🔄 Secret Rotation

### Rotating WhatsApp Secrets

1. **Generate new secret:**
```bash
python -c "import secrets; print(secrets.token_urlsafe(32))"
```

2. **Update Meta dashboard:**
   - Go to App Settings > Basic
   - Update App Secret
   - Save changes

3. **Update environment:**
```bash
# Cloud Foundry
cf set-env webhook-service META_APP_SECRET "new_secret"
cf restage webhook-service

# Kubernetes
kubectl create secret generic whatsapp-secrets \
  --from-literal=META_APP_SECRET="new_secret" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl rollout restart deployment/webhook-service
```

4. **Monitor for errors:**
```bash
# Check logs
cf logs webhook-service --recent

# Verify signature verification working
curl -X POST https://webhook.example.com/webhook \
  -H "X-Hub-Signature-256: sha256=..." \
  -d '{"test":"data"}'
```

### Rotating API Keys

1. **Generate new keys:**
```bash
# OCR Service API Key
python -c "import secrets; print(secrets.token_urlsafe(32))"

# SAP GRIR Service API Key
python -c "import secrets; print(secrets.token_urlsafe(32))"
```

2. **Update all services:**
```bash
# Update OCR service
cf set-env ocr-service OCR_SERVICE_API_KEY "new_key"

# Update services that call OCR
cf set-env webhook-service OCR_SERVICE_API_KEY "new_key"
cf set-env worker-service OCR_SERVICE_API_KEY "new_key"

# Restage
cf restage ocr-service
cf restage webhook-service
cf restage worker-service
```

3. **Test connectivity:**
```bash
# Test OCR service
curl -X POST https://ocr-internal.example.com/ocr/process \
  -H "X-API-Key: new_key" \
  -F "file=@test.pdf"
```

---

## 🧪 Testing Security Features

### 1. Test Signature Verification

```python
import hmac
import hashlib
import requests

# Your app secret
APP_SECRET = "test_secret_12345"

# Test payload
payload = b'{"test": "data"}'

# Compute signature
signature = hmac.new(
    APP_SECRET.encode('utf-8'),
    payload,
    hashlib.sha256
).hexdigest()

# Test request
response = requests.post(
    'http://localhost:8080/webhook',
    data=payload,
    headers={
        'X-Hub-Signature-256': f'sha256={signature}',
        'Content-Type': 'application/json'
    }
)

print(f"Status: {response.status_code}")
print(f"Response: {response.json()}")
```

**Expected:**
- Valid signature → 200 OK
- Invalid signature → 401 Unauthorized
- Missing signature → 401 Unauthorized

### 2. Test Rate Limiting

```bash
# Send 35 requests rapidly (limit is 30/min)
for i in {1..35}; do
  curl -X POST http://localhost:8080/webhook \
    -H "X-Hub-Signature-256: sha256=valid_signature" \
    -d '{"test":"'$i'"}'
  echo ""
done
```

**Expected:**
- First 30 requests → 200 OK
- Requests 31-35 → 429 Too Many Requests

### 3. Test Idempotency

```bash
# Send same message ID twice
MESSAGE_ID="test_msg_123"

# First request
curl -X POST http://localhost:8080/webhook \
  -d '{"entry":[{"changes":[{"value":{"messages":[{"id":"'$MESSAGE_ID'"}]}}]}]}'

# Second request (duplicate)
curl -X POST http://localhost:8080/webhook \
  -d '{"entry":[{"changes":[{"value":{"messages":[{"id":"'$MESSAGE_ID'"}]}}]}]}'
```

**Expected:**
- First request → Processed
- Second request → Ignored (already processed)

### 4. Test API Key Authentication

```bash
# Test OCR service without API key
curl -X POST http://localhost:8082/ocr/process \
  -F "file=@test.pdf"

# Should return 401 Unauthorized
```

```bash
# Test with valid API key
curl -X POST http://localhost:8082/ocr/process \
  -H "X-API-Key: your_api_key" \
  -F "file=@test.pdf"

# Should return 200 OK
```

### 5. Test Input Validation

```bash
# Test oversized file
dd if=/dev/zero of=large.pdf bs=1M count=20  # 20MB file
curl -X POST http://localhost:8082/ocr/process \
  -H "X-API-Key: your_api_key" \
  -F "file=@large.pdf"

# Should return 413 File Too Large
```

---

## 📊 Security Monitoring

### Key Metrics to Monitor

1. **Authentication Failures**
```bash
# Count signature verification failures
grep "Signature verification failed" audit.log | wc -l

# Count API key failures
grep "Invalid API key" *.log | wc -l
```

2. **Rate Limit Hits**
```bash
# Check rate limit events
grep "Rate limit exceeded" audit.log | tail -20
```

3. **Suspicious Activity**
```bash
# Multiple failures from same IP
grep "Invalid" audit.log | awk '{print $X}' | sort | uniq -c | sort -nr
```

### Alerting Thresholds

Set up alerts for:
- Signature verification failure rate > 5%
- API key failures > 10/hour
- Rate limit hits > 100/hour
- File size rejections spike
- SQL injection attempts detected

---

## ✅ Security Checklist

### Pre-Deployment

- [ ] All secrets configured (no placeholders)
- [ ] Secrets NOT in source code
- [ ] `.env` file in `.gitignore`
- [ ] META_APP_SECRET set correctly
- [ ] API keys generated (32+ characters)
- [ ] Redis password set
- [ ] TLS enabled for Redis (production)
- [ ] Network policies applied (Kyma)
- [ ] Services running as non-root user
- [ ] File size limits configured
- [ ] Rate limits tuned
- [ ] Audit logging enabled

### Post-Deployment

- [ ] Signature verification tested
- [ ] Rate limiting tested
- [ ] Idempotency tested
- [ ] API key auth tested on all services
- [ ] Network isolation verified (OCR not public)
- [ ] Temp files cleanup verified
- [ ] Logs show no sensitive data
- [ ] Audit logs collecting
- [ ] Health checks passing
- [ ] Monitoring/alerting configured

### Ongoing

- [ ] Review audit logs weekly
- [ ] Rotate secrets quarterly
- [ ] Update dependencies monthly
- [ ] Review security incidents
- [ ] Update documentation

---

## 🚨 Incident Response

### If Signature Verification Compromised

1. **Immediately rotate META_APP_SECRET:**
```bash
# Generate new secret
NEW_SECRET=$(python -c "import secrets; print(secrets.token_urlsafe(32))")

# Update Meta dashboard
# Update all webhook services
cf set-env webhook-service META_APP_SECRET "$NEW_SECRET"
cf restage webhook-service
```

2. **Review audit logs:**
```bash
# Find suspicious requests
grep "Signature verification failed" audit.log
```

3. **Block suspicious IPs if needed**

### If API Key Leaked

1. **Rotate affected keys immediately**
2. **Check audit logs for unauthorized access**
3. **Review all jobs processed during exposure window**
4. **Notify security team**

---

## 📚 References

- [Meta Webhook Security](https://developers.facebook.com/docs/graph-api/webhooks/getting-started#verification-requests)
- [OWASP API Security Top 10](https://owasp.org/www-project-api-security/)
- [Kyma Security Best Practices](https://kyma-project.io/docs/kyma/latest/04-operation-guides/security/)

---

## 🎉 Summary

Your system now implements **enterprise-grade security** across all components:

✅ **WhatsApp Webhook:** Signature verification, rate limiting, idempotency
✅ **Redis Queue:** Password protected, TLS support, hashed data
✅ **OCR Service:** API key auth, network isolation, input validation
✅ **CAP Service:** API key auth, parameterized queries, input validation
✅ **Worker:** Idempotency locking, authenticated calls
✅ **Audit Logging:** Complete security event tracking
✅ **Secrets Management:** Proper separation, no code exposure
