# Vendor-Enhanced GRIR Status System - Complete Guide

## 📋 Overview

This enhancement adds **vendor name extraction** and **vendor-code-based GRIR lookup** to the invoice processing system.

### What's New

**Before:** Invoice Number only → GRIR lookup → Sometimes ambiguous results

**After:** Invoice Number + Vendor Name → Vendor Code Resolution → Precise GRIR lookup

---

## 🏗️ Architecture

```
┌──────────────────────────────────────────────────────────────────┐
│                         WhatsApp User                            │
│                    Sends Invoice PDF                             │
└────────────────────────────┬─────────────────────────────────────┘
                             │
                             ▼
┌──────────────────────────────────────────────────────────────────┐
│                      Redis Queue Worker                          │
│                                                                  │
│  Step 1: Download PDF                                           │
│  Step 2: Call OCR Service ──────┐                               │
│  Step 3: Call CAP Service ───┐  │                               │
│  Step 4: Send WhatsApp Reply │  │                               │
└──────────────────────────────┼──┼───────────────────────────────┘
                               │  │
                               │  ▼
                               │  ┌────────────────────────────────┐
                               │  │     OCR Microservice           │
                               │  │                                │
                               │  │  • Extract Invoice Number      │
                               │  │  • Extract Vendor Name         │
                               │  │  • Normalize both              │
                               │  │  • Return with confidence      │
                               │  └────────────────────────────────┘
                               │
                               ▼
┌──────────────────────────────────────────────────────────────────┐
│                    CAP GRIR Service (SAP)                        │
│                                                                  │
│  Vendor Resolution:                                              │
│  ┌──────────────────────────────────────────┐                  │
│  │ 1. Normalize vendor name                 │                  │
│  │ 2. Query VW_VENDOR_MASTER                │                  │
│  │    • Exact match on normalized name      │                  │
│  │    • Fuzzy match with LIKE               │                  │
│  │    • Partial match on keywords           │                  │
│  │ 3. Return vendor code + confidence       │                  │
│  └──────────────────────────────────────────┘                  │
│                      │                                           │
│                      ▼                                           │
│  GRIR Lookup:                                                    │
│  ┌──────────────────────────────────────────┐                  │
│  │ 1. Query VW_GRIR_SUMMARY                 │                  │
│  │    WHERE vendor_code = X                 │                  │
│  │      AND invoice_ref = Y                 │                  │
│  │ 2. Fallback to normalized/fuzzy match    │                  │
│  │ 3. Get detailed line items               │                  │
│  │ 4. Return structured GRIR status         │                  │
│  └──────────────────────────────────────────┘                  │
└──────────────────────────────────────────────────────────────────┘
                               │
                               ▼
┌──────────────────────────────────────────────────────────────────┐
│                      SAP HANA Cloud                              │
│                                                                  │
│  VW_VENDOR_MASTER:                                               │
│  • VENDOR_CODE, VENDOR_NAME, VENDOR_NAME_NORM                   │
│                                                                  │
│  VW_GRIR_STATUS:                                                 │
│  • VENDOR_CODE, INVOICE_REF, INVOICE_REF_NORM                   │
│  • GR/IR details, PO info, amounts                              │
│                                                                  │
│  VW_GRIR_SUMMARY:                                                │
│  • Aggregated per invoice                                       │
│  • Overall status, totals                                       │
└──────────────────────────────────────────────────────────────────┘
```

---

## 📦 Components Delivered

### 1. Enhanced OCR Service

**File:** `enhanced_ocr_extractor.py`

**Features:**
- Extracts **invoice number** AND **vendor name**
- Multi-strategy vendor extraction:
  - Labeled fields (Vendor:, Supplier:, etc.)
  - Header analysis (first 10 lines)
  - Company name detection (Pvt Ltd, LLC, Inc, etc.)
- Vendor name normalization for matching
- Confidence scoring per extraction

**Output Format:**
```json
{
  "invoice_no": "INV-2024-001",
  "invoice_no_norm": "INV2024001",
  "vendor_name": "ABC Trading Pvt Ltd",
  "vendor_name_norm": "ABC TRADING PVT LTD",
  "confidence": 85,
  "method_used": "LEVEL1_TEXT",
  "vendor_extraction_strategy": "LABELED",
  "invoice_found": true,
  "vendor_found": true
}
```

### 2. SAP HANA Views

**File:** `sap_hana_views.sql`

**Views Created:**

#### VW_VENDOR_MASTER
- Maps vendor codes to names
- Includes normalized names for matching
- Filters active vendors only
- Supports fuzzy matching

#### VW_GRIR_STATUS
- Detailed GRIR line items
- Includes vendor code + invoice ref
- Normalized invoice references
- GR/IR matching status
- PO and payment details

#### VW_GRIR_SUMMARY
- Aggregated per invoice
- Overall GRIR status
- Total/matched/unmatched counts
- Open amounts

### 3. CAP Service

**Files:** `schema.cds`, `grir-service.js`

**API Endpoint:**
```
POST /grir/getGRIRStatus
Content-Type: application/json

{
  "vendorName": "ABC Trading Pvt Ltd",
  "invoiceRef": "INV-2024-001"
}
```

**Response:**
```json
{
  "success": true,
  "message": "GRIR status retrieved successfully",
  "invoice": {
    "reference": "INV-2024-001",
    "documentNumber": "5100000123",
    "documentDate": "2024-01-15",
    "grossAmount": 5000.00,
    "currency": "USD"
  },
  "vendor": {
    "inputVendorName": "ABC Trading Pvt Ltd",
    "matchedVendorName": "ABC TRADING PRIVATE LIMITED",
    "vendorCode": "1000001",
    "matchConfidence": 95,
    "matchMethod": "EXACT_MATCH"
  },
  "grir": {
    "overallStatus": "FULLY_MATCHED",
    "totalItems": 3,
    "matchedItems": 3,
    "unmatchedItems": 0,
    "totalAmount": 5000.00,
    "matchedAmount": 5000.00,
    "openAmount": 0.00
  },
  "po": {
    "number": "4500001234",
    "items": [...]
  }
}
```

### 4. Enhanced Worker

**File:** `enhanced_jobs.py`

**Changes:**
- Calls OCR to get invoice + vendor
- Calls CAP service (not direct SAP queries)
- Formats response with vendor match details
- Shows match confidence and method

---

## 🚀 Deployment Steps

### Step 1: Deploy HANA Views

```bash
# Connect to HANA Cloud
hdbsql -u SYSTEM -p YourPassword -n your-hana-host:30015

# Execute view creation
\i sap_hana_views.sql

# Verify views
SELECT COUNT(*) FROM VW_VENDOR_MASTER;
SELECT COUNT(*) FROM VW_GRIR_SUMMARY;
```

### Step 2: Deploy CAP Service

```bash
# Navigate to CAP project
cd sap-grir-service

# Copy files
cp schema.cds db/
cp grir-service.js srv/

# Install dependencies
npm install

# Build and deploy to Cloud Foundry
cds build
cf push
```

**package.json:**
```json
{
  "name": "sap-grir-service",
  "version": "1.0.0",
  "dependencies": {
    "@sap/cds": "^7.0.0",
    "@sap/hana-client": "^2.19.0",
    "express": "^4.18.0"
  },
  "cds": {
    "requires": {
      "db": {
        "kind": "hana",
        "credentials": {
          "host": "<hana-host>",
          "port": 30015,
          "user": "<user>",
          "password": "<password>"
        }
      }
    }
  }
}
```

### Step 3: Update OCR Service

```bash
# Update OCR microservice
cp enhanced_ocr_extractor.py /path/to/ocr-service/

# Update ocr_microservice.py to use EnhancedInvoiceExtractor
# Replace InvoiceOCRProcessor with EnhancedInvoiceExtractor

# Rebuild and redeploy
docker build -t ocr-service:v2 .
kubectl set image deployment/ocr-service ocr=ocr-service:v2
```

### Step 4: Update Worker

```bash
# Update worker job
cp enhanced_jobs.py /path/to/worker/

# Update worker.py to use process_enhanced_invoice_job
# Instead of process_invoice_job

# Set CAP service URL
export CAP_SERVICE_URL=https://cap-service.cfapps.sap.hana.ondemand.com

# Restart worker
docker-compose restart worker
# or
cf restage invoice-worker
```

---

## 🧪 Testing

### Test 1: End-to-End with Sample PDF

```bash
# Send test invoice via WhatsApp
# Should receive response with:
# - Vendor name from OCR
# - Vendor code from CAP
# - Match confidence
# - GRIR status
```

### Test 2: Vendor Resolution

```bash
# Test CAP service directly
curl -X POST https://cap-service.com/grir/getGRIRStatus \
  -H "Content-Type: application/json" \
  -d '{
    "vendorName": "ABC TRADING",
    "invoiceRef": "INV-2024-001"
  }'
```

### Test 3: Vendor Not Found

```bash
# Test with non-existent vendor
curl -X POST https://cap-service.com/grir/getGRIRStatus \
  -H "Content-Type: application/json" \
  -d '{
    "vendorName": "NONEXISTENT VENDOR XYZ",
    "invoiceRef": "INV-2024-001"
  }'

# Should return 404 with message
```

---

## 🎛️ Configuration

### Vendor Matching Rules

**Adjust in `grir-service.js`:**

```javascript
// Increase fuzzy match threshold
if (matchScore > 60) {  // Change to 70 for stricter matching
    return { success: true, ... };
}

// Add more vendor name patterns
const companyIndicators = [
    'PVT LTD',
    'PRIVATE LIMITED',
    'LLC',
    'INCORPORATED',
    // Add more...
];
```

### Invoice Normalization

**Adjust in `enhanced_ocr_extractor.py`:**

```python
@staticmethod
def _normalize_invoice_number(invoice_no: str) -> str:
    # Customize normalization rules
    normalized = invoice_no.upper()
    normalized = normalized.replace('-', '')
    # Add more rules...
    return normalized
```

---

## 📊 Monitoring

### CAP Service Logs

```bash
# Cloud Foundry
cf logs sap-grir-service --recent

# Look for:
# [Vendor Resolution] Starting resolution for: ABC TRADING
# [Vendor Resolution] EXACT match found: 1000001
# [GRIR Query] Querying: vendor=1000001, invoice=INV-2024-001
```

### Worker Logs

```bash
# Check enhanced job processing
docker-compose logs worker | grep "Enhanced Job"

# Look for:
# [Enhanced Job] Processing: msg_123
# Step 2: Extracting invoice data (invoice + vendor)
# ✓ Extracted: invoice=INV-2024-001, vendor=ABC TRADING
# Step 3: Querying CAP GRIR service
# [Enhanced Job Complete] Invoice INV-2024-001 processed in 15.2s
```

---

## 🐛 Troubleshooting

### Issue: Vendor Not Found

**Symptom:** All invoices return "Vendor not found"

**Check:**
```sql
-- Are vendors in master?
SELECT COUNT(*) FROM VW_VENDOR_MASTER;

-- Check normalization
SELECT VENDOR_CODE, VENDOR_NAME, VENDOR_NAME_NORM 
FROM VW_VENDOR_MASTER 
LIMIT 10;
```

**Solution:**
- Verify VW_VENDOR_MASTER has data
- Check normalization rules match
- Lower fuzzy match threshold

### Issue: Low Match Confidence

**Symptom:** Vendors match but confidence < 70%

**Solution:**
```javascript
// In grir-service.js, adjust scoring
function calculateMatchScore(str1, str2) {
    // Add bonus for keyword matches
    const keywords = ['PVT', 'LTD', 'LLC'];
    let bonus = 0;
    for (const kw of keywords) {
        if (str1.includes(kw) && str2.includes(kw)) {
            bonus += 10;
        }
    }
    return Math.min(100, similarity + bonus);
}
```

### Issue: Multiple Vendor Matches

**Symptom:** Same vendor name matches multiple codes

**Solution:**
- Use `ACTIVE_RANK` to prefer active vendors
- Add GST/VAT number matching (future enhancement)
- Manual vendor code mapping table

---

## 🔮 Future Enhancements

### 1. Address Matching
```sql
-- Add to vendor resolution
WHERE VENDOR_NAME_NORM LIKE '%ABC%'
  AND CITY = 'NEW YORK'
  AND POSTAL_CODE = '10001'
```

### 2. GST/VAT Number
```sql
-- Add to VW_VENDOR_MASTER
STCEG AS VAT_NUMBER

-- Match on VAT if available
WHERE VENDOR_NAME_NORM LIKE '%ABC%'
  OR STCEG = 'GST123456789'
```

### 3. Machine Learning
- Train ML model on historical matches
- Improve fuzzy matching accuracy
- Auto-learn vendor name variations

### 4. Vendor Alias Table
```sql
CREATE TABLE VENDOR_ALIASES (
    VENDOR_CODE VARCHAR(10),
    ALIAS VARCHAR(100),
    ALIAS_NORM VARCHAR(100)
);

-- Query aliases before fuzzy match
```

---

## 📈 Performance

### Expected Processing Times

| Step | Time | Notes |
|------|------|-------|
| OCR (vendor extraction) | +2-3s | Additional extraction |
| Vendor resolution | 50-200ms | HANA query |
| GRIR lookup | 100-300ms | With vendor code |
| **Total** | **12-35s** | vs 10-30s before |

### Optimization Tips

1. **Index vendor names:**
```sql
CREATE INDEX IDX_VENDOR_NAME ON VW_VENDOR_MASTER(VENDOR_NAME_NORM);
```

2. **Cache frequent vendors:**
```javascript
const vendorCache = new Map();
// Cache vendor codes for 1 hour
```

3. **Parallel queries:**
```javascript
// Query vendor and invoice simultaneously
const [vendorResult, invoiceResult] = await Promise.all([
    resolveVendor(vendorName),
    getInvoicePreview(invoiceRef)
]);
```

---

## ✅ Validation Checklist

- [ ] HANA views created and populated
- [ ] CAP service deployed and accessible
- [ ] OCR service updated with vendor extraction
- [ ] Worker updated to use enhanced jobs
- [ ] CAP_SERVICE_URL configured in worker
- [ ] End-to-end test completed
- [ ] Vendor matching accuracy acceptable (>80%)
- [ ] GRIR lookups returning correct data
- [ ] WhatsApp responses formatted correctly
- [ ] Logs showing vendor resolution details
- [ ] Performance within acceptable range
- [ ] Documentation updated

---

## 📞 Support

For issues:
1. Check CAP service logs for vendor resolution
2. Check worker logs for job processing
3. Query HANA views directly to verify data
4. Test CAP endpoint with curl
5. Verify OCR output includes vendor_name

---

**🎉 Enhancement Complete!** Your system now provides accurate, vendor-aware GRIR status lookups.
