# WhatsApp OCR Admin Dashboard - Complete Implementation Guide

## 📋 Overview

Complete admin dashboard for monitoring WhatsApp OCR invoice processing with:
- HANA Cloud optimized logging tables
- CAP OData V4 service with KPI calculations
- SAPUI5 Fiori 3 dashboard with charts and analytics

---

## 🗄️ Database Layer (HANA Cloud)

### Tables Created

#### WA_OCR_LOG (Main Logging Table)
- **Memory optimized**: Uses TINYINT for status codes, short NVARCHAR lengths
- **Column store**: Better compression and performance
- **Indexes**: On frequently queried columns (CREATED_AT, STATUS, INVOICE_NO)
- **Partitioning ready**: Can partition by CREATED_AT for data retention

**Size estimation:**
- Per record: ~300 bytes (compressed)
- 1M records: ~300MB
- 10M records: ~3GB

#### WA_STATUS_CODE & WA_ERROR_CODE (Lookup Tables)
- Reduces memory by storing codes instead of text strings
- Pre-populated with standard codes

#### VW_WA_OCR_LOG_DASHBOARD (Reporting View)
- Joins all lookups
- Computed fields (PROCESS_SPEED, CONFIDENCE_LEVEL)
- Dashboard-ready format

### Deployment

```bash
# Connect to HANA Cloud
hdbsql -u SYSTEM -p Password -n your-hana-host:30015

# Execute DDL
\i hana_logging_ddl.sql

# Verify
SELECT COUNT(*) FROM WA_OCR_LOG;
SELECT * FROM WA_STATUS_CODE;
SELECT * FROM WA_ERROR_CODE;
```

### Data Retention

```sql
-- Schedule cleanup procedure (run monthly)
CALL SP_CLEANUP_OLD_LOGS(90);  -- Delete logs older than 90 days
```

---

## 🔌 CAP Service Layer

### Project Structure

```
admin-log-service/
├── db/
│   └── admin-log-schema.cds         # CDS data model
├── srv/
│   ├── admin-log-service.cds        # Service definition
│   └── admin-log-service.js         # Service implementation
├── app/
│   └── dashboard/                   # SAPUI5 app (see below)
├── package.json
└── xs-security.json                 # XSUAA configuration
```

### Key Files

#### 1. admin-log-schema.cds
Defines entities mapped to HANA tables:
- `LogEntries` → WA_OCR_LOG
- `LogEntriesView` → VW_WA_OCR_LOG_DASHBOARD
- `StatusCodes` → WA_STATUS_CODE
- `ErrorCodes` → WA_ERROR_CODE

#### 2. admin-log-service.js
Implements:
- `getKPIs()` - Calculate dashboard KPIs
- `getRecentFailures()` - Fetch recent failures
- `retryJob()` - Retry failed processing

**KPIs Calculated:**
- Total requests, success/failure counts
- Success rate, OCR success rate
- Average processing time
- OCR method distribution
- Top failure reasons
- Requests per day time series

#### 3. REST API Endpoints

```bash
# Get KPIs
GET /api/admin/kpis?from=2024-01-01T00:00:00Z&to=2024-01-31T23:59:59Z

# Get recent failures
GET /api/admin/failures?limit=20

# Retry job
POST /api/admin/retry
Body: { "log_id": 12345 }
```

### Security Configuration

#### xs-security.json
```json
{
  "xsappname": "wa-ocr-admin",
  "tenant-mode": "dedicated",
  "scopes": [
    {
      "name": "$XSAPPNAME.Admin",
      "description": "Admin access to all features"
    },
    {
      "name": "$XSAPPNAME.Viewer",
      "description": "Read-only access"
    }
  ],
  "role-templates": [
    {
      "name": "Admin",
      "description": "Administrator",
      "scope-references": [
        "$XSAPPNAME.Admin"
      ]
    },
    {
      "name": "Viewer",
      "description": "Viewer",
      "scope-references": [
        "$XSAPPNAME.Viewer"
      ]
    }
  ]
}
```

### Deployment

```bash
# Install dependencies
npm install @sap/cds @sap/hana-client express

# Local development
cds watch

# Deploy to Cloud Foundry
cds build
cf push

# Bind services
cf bind-service admin-log-service hana-db
cf bind-service admin-log-service xsuaa-instance
cf restage admin-log-service
```

---

## 🎨 SAPUI5 Dashboard

### Project Structure

```
dashboard/
├── webapp/
│   ├── controller/
│   │   ├── App.controller.js
│   │   ├── Dashboard.controller.js
│   │   ├── LogList.controller.js
│   │   └── LogDetail.controller.js
│   ├── view/
│   │   ├── App.view.xml
│   │   ├── Dashboard.view.xml
│   │   ├── LogList.view.xml
│   │   └── LogDetail.view.xml
│   ├── model/
│   │   └── formatter.js
│   ├── css/
│   │   └── style.css
│   ├── i18n/
│   │   └── i18n.properties
│   ├── manifest.json               # App descriptor
│   ├── Component.js
│   └── index.html
├── ui5.yaml
└── package.json
```

### Key Features

#### 1. Dashboard View (Dashboard.view.xml)
- **KPI Tiles**: 6 tiles showing key metrics
  - Total Requests
  - Success Count (with %)
  - Failure Count
  - Avg Processing Time
  - OCR Success Rate
  - Avg OCR Confidence

- **Charts (VizFrame)**:
  - Requests per day (line chart)
  - Status distribution (donut chart)
  - OCR method usage (column chart)
  - Top failure reasons (bar chart)

- **Recent Failures Table**:
  - Last 20 failures
  - Retry button (Admin only)
  - Navigate to detail

#### 2. Log List View (LogList.view.xml)
```xml
<!-- Filter Bar -->
<FilterBar>
  - Date Range Selector
  - Status Filter (Success/Failure)
  - OCR Method Filter
  - Confidence Range Slider
  - Vendor Code Search
  - Invoice Number Search
</FilterBar>

<!-- Results Table -->
<Table>
  Columns:
  - Created At
  - Final Status (with color)
  - Invoice No
  - Vendor Code
  - OCR Confidence (progress indicator)
  - OCR Method (badge)
  - GRIR Status
  - Process Time
  - Error Code
  - Actions (View Detail)
</Table>

<!-- Export to CSV -->
<Button icon="sap-icon://excel-attachment" press="onExport" />
```

#### 3. Log Detail View (LogDetail.view.xml)
```xml
<!-- Timeline View -->
<Timeline>
  Step 1: Message Received
  Step 2: OCR Processing
  Step 3: Vendor Resolution
  Step 4: SAP HANA Query
  Step 5: Reply Sent
</Timeline>

<!-- Detail Sections -->
<ObjectPageLayout>
  Section 1: Overview
  Section 2: OCR Results
  Section 3: Vendor Information
  Section 4: GRIR Status
  Section 5: Error Details (if failed)
</ObjectPageLayout>

<!-- Actions (Admin only) -->
<Button text="Retry Processing" press="onRetry" />
<Button text="Resend Reply" press="onResend" />
```

### Controllers

#### Dashboard.controller.js
```javascript
onInit: function() {
  // Initialize dashboard model
  var oDashboardModel = new JSONModel({
    kpis: {},
    recentFailures: [],
    statusDistribution: []
  });
  this.getView().setModel(oDashboardModel, "dashboard");
  
  // Load data
  this._loadKPIs();
  this._loadRecentFailures();
},

_loadKPIs: function() {
  // Call CAP service getKPIs function
  var oModel = this.getView().getModel();
  var that = this;
  
  oModel.callFunction("/getKPIs", {
    urlParameters: {
      from: this._getFromDate(),
      to: this._getToDate()
    },
    success: function(oData) {
      that.getView().getModel("dashboard").setProperty("/kpis", oData);
      that._processStatusDistribution(oData);
    },
    error: function(oError) {
      MessageBox.error("Failed to load KPIs");
    }
  });
},

onRetryJob: function(oEvent) {
  var oItem = oEvent.getSource().getBindingContext("dashboard").getObject();
  var that = this;
  
  // Call retry action
  var oModel = this.getView().getModel();
  oModel.callFunction("/retryJob", {
    method: "POST",
    urlParameters: {
      LOG_ID: oItem.LOG_ID
    },
    success: function(oData) {
      MessageToast.show("Job retry initiated");
      that._loadRecentFailures();  // Refresh
    }
  });
}
```

#### LogList.controller.js
```javascript
onFilterSearch: function() {
  var aFilters = [];
  
  // Date range filter
  if (this._fromDate && this._toDate) {
    aFilters.push(
      new Filter("CREATED_AT", FilterOperator.BT, this._fromDate, this._toDate)
    );
  }
  
  // Status filter
  var sStatus = this.byId("statusFilter").getSelectedKey();
  if (sStatus) {
    aFilters.push(new Filter("FINAL_STATUS_TYPE", FilterOperator.EQ, sStatus));
  }
  
  // OCR method filter
  var sMethod = this.byId("methodFilter").getSelectedKey();
  if (sMethod) {
    aFilters.push(new Filter("OCR_METHOD", FilterOperator.EQ, sMethod));
  }
  
  // Confidence range
  var iMinConf = this.byId("confSlider").getValue();
  aFilters.push(new Filter("OCR_CONFIDENCE", FilterOperator.GE, iMinConf));
  
  // Apply filters
  this.byId("logsTable").getBinding("items").filter(aFilters);
},

onExport: function() {
  var oTable = this.byId("logsTable");
  var oExport = new Export({
    exportType: new ExportTypeCSV(),
    models: oTable.getModel(),
    rows: {
      path: oTable.getBinding("items").getPath()
    },
    columns: [...]
  });
  
  oExport.saveFile("logs_export").then(function() {
    MessageToast.show("Export completed");
  });
}
```

### Running Locally

#### 1. Mock Mode (No Backend)
```bash
# Install dependencies
npm install

# Run with mock data
npm run start-mock

# Open browser
http://localhost:8080/index.html?sap-ui-xx-componentPreload=off
```

#### 2. Connect to CAP Service
```bash
# Update manifest.json datasource URI
"mainService": {
  "uri": "http://localhost:4004/odata/v4/admin/"
}

# Run
npm start
```

### Deployment to BTP

#### Option 1: HTML5 Application Repository
```bash
# Build
npm run build

# Deploy
cf deploy mta_archives/dashboard_1.0.0.mtar

# Create destination
cf create-service destination lite dest-admin-log
cf bind-service dashboard dest-admin-log
```

#### Option 2: SAP Work Zone
```bash
# Build
npm run build:workzone

# Upload to Work Zone content manager
# 1. Go to Work Zone admin
# 2. Channel Manager > HTML5 Apps
# 3. Upload built app
# 4. Add to site
```

### Destination Configuration

Create destination in BTP cockpit:

```
Name: admin-log-service
Type: HTTP
URL: https://admin-log-service.cfapps.sap.hana.ondemand.com
Proxy Type: Internet
Authentication: OAuth2UserTokenExchange
Client ID: <from XSUAA binding>
Client Secret: <from XSUAA binding>
Token Service URL: <from XSUAA binding>

Additional Properties:
HTML5.DynamicDestination: true
WebIDEEnabled: true
WebIDEUsage: odata_gen
```

---

## 🧪 Testing

### Test Data Generation

```sql
-- Insert test logs
DO BEGIN
  DECLARE i INTEGER;
  FOR i IN 1..100 DO
    INSERT INTO WA_OCR_LOG (
      CORRELATION_ID,
      MESSAGE_ID,
      SENDER_HASH,
      MEDIA_TYPE,
      MEDIA_SIZE_KB,
      INVOICE_NO,
      VENDOR_NAME_SHORT,
      OCR_CONFIDENCE,
      OCR_METHOD,
      OCR_STATUS,
      VENDOR_CODE,
      VENDOR_MATCH_CONF,
      PO_NO,
      GR_TOTAL,
      IR_TOTAL,
      OPEN_AMOUNT,
      GRIR_STATUS,
      PROCESS_MS,
      FINAL_STATUS,
      CLIENT_IP
    ) VALUES (
      SYSUUID,
      'msg_' || TO_VARCHAR(i),
      LEFT(SYSUUID, 16),
      'application/pdf',
      RAND() * 2000,
      'INV-2024-' || LPAD(TO_VARCHAR(i), 4, '0'),
      'TEST VENDOR ' || TO_VARCHAR(i),
      50 + RAND() * 50,
      CASE MOD(i, 3)
        WHEN 0 THEN 'L1_TEXT'
        WHEN 1 THEN 'L2_OCR'
        ELSE 'L3_PAID'
      END,
      CASE WHEN RAND() > 0.2 THEN 1 ELSE 2 END,
      '100' || LPAD(TO_VARCHAR(i), 4, '0'),
      90 + RAND() * 10,
      '450' || LPAD(TO_VARCHAR(i), 4, '0'),
      1000 + RAND() * 9000,
      1000 + RAND() * 9000,
      RAND() * 1000,
      CASE WHEN RAND() > 0.3 THEN 'FULLY_MATCHED' ELSE 'PARTIALLY_MATCHED' END,
      5000 + RAND() * 20000,
      CASE WHEN RAND() > 0.2 THEN 1 ELSE 7 END,
      '192.168.1.' || TO_VARCHAR(1 + MOD(i, 255))
    );
  END FOR;
END;
```

### Test API Endpoints

```bash
# Test KPIs
curl "http://localhost:4004/odata/v4/admin/getKPIs(from='2024-01-01T00:00:00Z',to='2024-12-31T23:59:59Z')"

# Test recent failures
curl "http://localhost:4004/odata/v4/admin/getRecentFailures(limit=10)"

# Test logs query
curl "http://localhost:4004/odata/v4/admin/Logs?\$top=10&\$filter=FINAL_STATUS_TYPE eq 'SUCCESS'"
```

---

## 📊 Performance Optimization

### HANA Optimization
```sql
-- Update statistics regularly
UPDATE STATISTICS ON WA_OCR_LOG WITH FULLSCAN;

-- Check index usage
SELECT * FROM M_CS_ALL_COLUMNS 
WHERE TABLE_NAME = 'WA_OCR_LOG' 
ORDER BY MEMORY_SIZE_IN_TOTAL DESC;

-- Merge delta storage
MERGE DELTA OF WA_OCR_LOG;
```

### CAP Service Optimization
```javascript
// Use $select to limit fields
const logs = await SELECT.from(Logs)
  .columns('LOG_ID', 'CREATED_AT', 'INVOICE_NO')
  .limit(100);

// Use $top and $skip for paging
// Automatically handled by CAP OData
```

### UI5 Optimization
```javascript
// Use growing list for large datasets
<Table growing="true" growingThreshold="50" />

// Lazy load charts
this._chartLoaded = false;
onAfterRendering: function() {
  if (!this._chartLoaded) {
    this._loadChartData();
    this._chartLoaded = true;
  }
}
```

---

## 🔐 Security Checklist

- [ ] XSUAA instance created and bound
- [ ] Roles assigned to users (Admin/Viewer)
- [ ] Destination configured with OAuth2
- [ ] CORS configured if needed
- [ ] PII fields (SENDER_HASH, CLIENT_IP) hidden from UI
- [ ] Retry action restricted to Admin role
- [ ] CAP service uses @restrict annotations
- [ ] HANA user has least privilege (SELECT only)

---

## 📚 Additional Resources

- [CAP Documentation](https://cap.cloud.sap/docs/)
- [SAPUI5 SDK](https://sapui5.hana.ondemand.com/)
- [SAP HANA Cloud Guide](https://help.sap.com/hana_cloud)
- [BTP Deployment Guide](https://help.sap.com/btp)

---

## 🎉 Summary

You now have a complete admin dashboard with:
✅ Memory-optimized HANA logging (< 300 bytes/record)
✅ CAP OData V4 service with KPI calculations
✅ SAPUI5 Fiori 3 dashboard with charts
✅ Role-based access control
✅ Export to CSV functionality
✅ Retry failed jobs capability
