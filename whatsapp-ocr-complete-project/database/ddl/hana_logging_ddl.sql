-- ============================================================================
-- SAP HANA Cloud Logging Tables - Memory Optimized
-- Project: WhatsApp OCR Invoice Processing
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Table 1: WA_OCR_LOG (Main Logging Table)
-- Memory-efficient design with minimal data types
-- ----------------------------------------------------------------------------

CREATE COLUMN TABLE WA_OCR_LOG (
    -- Primary key
    LOG_ID BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    
    -- Timestamps
    CREATED_AT TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UPDATED_AT TIMESTAMP,
    
    -- Correlation tracking
    CORRELATION_ID NVARCHAR(36) NOT NULL,  -- UUID
    MESSAGE_ID NVARCHAR(50) NOT NULL,      -- WhatsApp message ID
    
    -- Sender info (hashed for privacy)
    SENDER_HASH NVARCHAR(16) NOT NULL,     -- SHA256 first 16 chars
    
    -- Media info
    MEDIA_TYPE NVARCHAR(20),               -- 'pdf', 'image/jpeg', etc.
    MEDIA_SIZE_KB INTEGER,                 -- Size in KB
    
    -- OCR results
    INVOICE_NO NVARCHAR(30),               -- Extracted invoice number
    VENDOR_NAME_SHORT NVARCHAR(50),        -- Truncated vendor name
    OCR_CONFIDENCE TINYINT,                -- 0-100
    OCR_METHOD NVARCHAR(10),               -- 'L1_TEXT', 'L2_OCR', 'L3_PAID'
    OCR_STATUS TINYINT NOT NULL,           -- Status code (see lookup table)
    
    -- Vendor resolution
    VENDOR_CODE NVARCHAR(10),              -- SAP vendor code
    VENDOR_MATCH_CONF TINYINT,             -- 0-100
    
    -- GRIR info
    PO_NO NVARCHAR(10),                    -- Purchase order number
    GR_TOTAL DECIMAL(15,2),                -- Goods receipt total
    IR_TOTAL DECIMAL(15,2),                -- Invoice receipt total
    OPEN_AMOUNT DECIMAL(15,2),             -- Open amount
    GRIR_STATUS NVARCHAR(20),              -- 'FULLY_MATCHED', etc.
    
    -- Processing metrics
    PROCESS_MS INTEGER,                    -- Processing time in milliseconds
    FINAL_STATUS TINYINT NOT NULL,         -- Final status code
    
    -- Error tracking
    ERROR_CODE NVARCHAR(20),               -- Short error code
    ERROR_MSG_SHORT NVARCHAR(200),         -- Truncated error message
    
    -- Security audit
    CLIENT_IP NVARCHAR(45),                -- IPv4/IPv6
    
    -- Indexes for frequent queries
    INDEX IDX_CREATED_AT (CREATED_AT DESC),
    INDEX IDX_CORRELATION_ID (CORRELATION_ID),
    INDEX IDX_MESSAGE_ID (MESSAGE_ID),
    INDEX IDX_FINAL_STATUS (FINAL_STATUS),
    INDEX IDX_INVOICE_NO (INVOICE_NO),
    INDEX IDX_VENDOR_CODE (VENDOR_CODE)
) 
UNLOAD PRIORITY 5 AUTO MERGE;  -- Auto-merge for better compression

-- Add comment
COMMENT ON TABLE WA_OCR_LOG IS 'WhatsApp OCR processing audit log - memory optimized';


-- ----------------------------------------------------------------------------
-- Table 2: WA_STATUS_CODE (Lookup Table)
-- Reduces memory by using codes instead of strings
-- ----------------------------------------------------------------------------

CREATE COLUMN TABLE WA_STATUS_CODE (
    STATUS_CODE TINYINT PRIMARY KEY,
    STATUS_NAME NVARCHAR(30) NOT NULL,
    STATUS_DESC NVARCHAR(100),
    STATUS_TYPE NVARCHAR(20) NOT NULL  -- 'SUCCESS', 'FAILURE', 'PENDING'
);

-- Insert standard status codes
INSERT INTO WA_STATUS_CODE VALUES (0, 'PENDING', 'Job queued, not yet processed', 'PENDING');
INSERT INTO WA_STATUS_CODE VALUES (1, 'SUCCESS', 'Successfully processed', 'SUCCESS');
INSERT INTO WA_STATUS_CODE VALUES (2, 'OCR_FAILED', 'OCR extraction failed', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (3, 'VENDOR_NOT_FOUND', 'Vendor not found in SAP', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (4, 'INVOICE_NOT_FOUND', 'Invoice not found in SAP', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (5, 'RATE_LIMITED', 'Rate limit exceeded', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (6, 'INVALID_FILE', 'Invalid file type or size', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (7, 'PROCESSING_ERROR', 'Unexpected processing error', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (8, 'SIGNATURE_FAILED', 'Signature verification failed', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (9, 'DUPLICATE_REJECTED', 'Duplicate message rejected', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (10, 'TIMEOUT', 'Processing timeout', 'FAILURE');

COMMENT ON TABLE WA_STATUS_CODE IS 'Status code lookup table';


-- ----------------------------------------------------------------------------
-- Table 3: WA_ERROR_CODE (Error Code Lookup)
-- ----------------------------------------------------------------------------

CREATE COLUMN TABLE WA_ERROR_CODE (
    ERROR_CODE NVARCHAR(20) PRIMARY KEY,
    ERROR_DESC NVARCHAR(200) NOT NULL,
    ERROR_CATEGORY NVARCHAR(30) NOT NULL,  -- 'OCR', 'SAP', 'NETWORK', 'SECURITY'
    IS_RETRYABLE TINYINT DEFAULT 1         -- 1 = can retry, 0 = permanent failure
);

-- Insert common error codes
INSERT INTO WA_ERROR_CODE VALUES ('OCR_NO_TEXT', 'No text extracted from document', 'OCR', 0);
INSERT INTO WA_ERROR_CODE VALUES ('OCR_LOW_CONF', 'OCR confidence too low', 'OCR', 1);
INSERT INTO WA_ERROR_CODE VALUES ('OCR_TIMEOUT', 'OCR service timeout', 'OCR', 1);
INSERT INTO WA_ERROR_CODE VALUES ('OCR_SERVICE_DOWN', 'OCR service unavailable', 'OCR', 1);
INSERT INTO WA_ERROR_CODE VALUES ('VENDOR_NO_MATCH', 'No vendor match found', 'SAP', 0);
INSERT INTO WA_ERROR_CODE VALUES ('VENDOR_MULTI_MATCH', 'Multiple vendors matched', 'SAP', 0);
INSERT INTO WA_ERROR_CODE VALUES ('HANA_CONN_FAILED', 'HANA connection failed', 'SAP', 1);
INSERT INTO WA_ERROR_CODE VALUES ('HANA_QUERY_ERROR', 'HANA query error', 'SAP', 1);
INSERT INTO WA_ERROR_CODE VALUES ('NETWORK_TIMEOUT', 'Network request timeout', 'NETWORK', 1);
INSERT INTO WA_ERROR_CODE VALUES ('WHATSAPP_SEND_FAIL', 'WhatsApp send failed', 'NETWORK', 1);
INSERT INTO WA_ERROR_CODE VALUES ('RATE_LIMIT_IP', 'IP rate limit exceeded', 'SECURITY', 1);
INSERT INTO WA_ERROR_CODE VALUES ('RATE_LIMIT_SENDER', 'Sender rate limit exceeded', 'SECURITY', 1);
INSERT INTO WA_ERROR_CODE VALUES ('INVALID_SIGNATURE', 'Invalid webhook signature', 'SECURITY', 0);
INSERT INTO WA_ERROR_CODE VALUES ('INVALID_FILE_TYPE', 'File type not allowed', 'SECURITY', 0);
INSERT INTO WA_ERROR_CODE VALUES ('FILE_TOO_LARGE', 'File size exceeds limit', 'SECURITY', 0);

COMMENT ON TABLE WA_ERROR_CODE IS 'Error code lookup table with retry info';


-- ----------------------------------------------------------------------------
-- View: VW_WA_OCR_LOG_DASHBOARD
-- Dashboard-friendly view with joined descriptions
-- ----------------------------------------------------------------------------

CREATE VIEW VW_WA_OCR_LOG_DASHBOARD AS
SELECT 
    -- IDs and tracking
    L.LOG_ID,
    L.CREATED_AT,
    L.CORRELATION_ID,
    L.MESSAGE_ID,
    L.SENDER_HASH,
    
    -- Media
    L.MEDIA_TYPE,
    L.MEDIA_SIZE_KB,
    
    -- OCR results
    L.INVOICE_NO,
    L.VENDOR_NAME_SHORT,
    L.OCR_CONFIDENCE,
    L.OCR_METHOD,
    S.STATUS_NAME AS OCR_STATUS_NAME,
    S.STATUS_DESC AS OCR_STATUS_DESC,
    
    -- Vendor
    L.VENDOR_CODE,
    L.VENDOR_MATCH_CONF,
    
    -- GRIR
    L.PO_NO,
    L.GR_TOTAL,
    L.IR_TOTAL,
    L.OPEN_AMOUNT,
    L.GRIR_STATUS,
    
    -- Processing
    L.PROCESS_MS,
    FS.STATUS_NAME AS FINAL_STATUS_NAME,
    FS.STATUS_TYPE AS FINAL_STATUS_TYPE,
    
    -- Error info
    L.ERROR_CODE,
    E.ERROR_DESC AS ERROR_DESCRIPTION,
    E.ERROR_CATEGORY,
    E.IS_RETRYABLE,
    L.ERROR_MSG_SHORT,
    
    -- Security
    L.CLIENT_IP,
    
    -- Computed fields
    CASE 
        WHEN L.PROCESS_MS < 5000 THEN 'FAST'
        WHEN L.PROCESS_MS < 15000 THEN 'MEDIUM'
        ELSE 'SLOW'
    END AS PROCESS_SPEED,
    
    CASE 
        WHEN L.OCR_CONFIDENCE >= 90 THEN 'HIGH'
        WHEN L.OCR_CONFIDENCE >= 70 THEN 'MEDIUM'
        WHEN L.OCR_CONFIDENCE >= 50 THEN 'LOW'
        ELSE 'VERY_LOW'
    END AS CONFIDENCE_LEVEL

FROM WA_OCR_LOG L
    LEFT JOIN WA_STATUS_CODE S ON L.OCR_STATUS = S.STATUS_CODE
    LEFT JOIN WA_STATUS_CODE FS ON L.FINAL_STATUS = FS.STATUS_CODE
    LEFT JOIN WA_ERROR_CODE E ON L.ERROR_CODE = E.ERROR_CODE;

COMMENT ON VIEW VW_WA_OCR_LOG_DASHBOARD IS 'Dashboard view with formatted fields and descriptions';


-- ----------------------------------------------------------------------------
-- Partitioning Strategy (Optional - for high volume)
-- Partition by month for efficient data retention
-- ----------------------------------------------------------------------------

-- Example: Partition by CREATED_AT month
-- ALTER TABLE WA_OCR_LOG PARTITION BY RANGE (CREATED_AT) (
--     PARTITION P202401 VALUES < '2024-02-01',
--     PARTITION P202402 VALUES < '2024-03-01',
--     PARTITION P202403 VALUES < '2024-04-01',
--     -- Add more partitions as needed
--     PARTITION P_MAX VALUES < MAXVALUE
-- );


-- ----------------------------------------------------------------------------
-- Data Retention Procedure
-- Delete logs older than 90 days (configurable)
-- ----------------------------------------------------------------------------

CREATE PROCEDURE SP_CLEANUP_OLD_LOGS (
    IN RETENTION_DAYS INTEGER DEFAULT 90
)
LANGUAGE SQLSCRIPT
SQL SECURITY INVOKER
AS
BEGIN
    DECLARE v_cutoff_date TIMESTAMP;
    DECLARE v_deleted_count BIGINT;
    
    -- Calculate cutoff date
    v_cutoff_date := ADD_DAYS(CURRENT_TIMESTAMP, -RETENTION_DAYS);
    
    -- Delete old logs
    DELETE FROM WA_OCR_LOG
    WHERE CREATED_AT < :v_cutoff_date;
    
    v_deleted_count := ::ROWCOUNT;
    
    -- Log cleanup action
    INSERT INTO WA_OCR_LOG (
        CORRELATION_ID,
        MESSAGE_ID,
        SENDER_HASH,
        OCR_STATUS,
        FINAL_STATUS,
        ERROR_MSG_SHORT
    ) VALUES (
        'SYSTEM',
        'CLEANUP',
        'SYSTEM',
        1,
        1,
        'Deleted ' || :v_deleted_count || ' logs older than ' || :RETENTION_DAYS || ' days'
    );
    
    -- Merge delta storage for better compression
    MERGE DELTA OF WA_OCR_LOG;
END;

COMMENT ON PROCEDURE SP_CLEANUP_OLD_LOGS IS 'Delete logs older than specified days';


-- ----------------------------------------------------------------------------
-- Grants (adjust based on your user setup)
-- ----------------------------------------------------------------------------

-- Grant read access to CAP service user
GRANT SELECT ON WA_OCR_LOG TO CAP_SERVICE_USER;
GRANT SELECT ON WA_STATUS_CODE TO CAP_SERVICE_USER;
GRANT SELECT ON WA_ERROR_CODE TO CAP_SERVICE_USER;
GRANT SELECT ON VW_WA_OCR_LOG_DASHBOARD TO CAP_SERVICE_USER;

-- Grant insert for logging from worker
GRANT INSERT ON WA_OCR_LOG TO WORKER_SERVICE_USER;
GRANT UPDATE ON WA_OCR_LOG TO WORKER_SERVICE_USER;

-- Grant execute on cleanup procedure to admin
GRANT EXECUTE ON SP_CLEANUP_OLD_LOGS TO DB_ADMIN;


-- ----------------------------------------------------------------------------
-- Statistics and Optimization
-- ----------------------------------------------------------------------------

-- Update statistics for better query optimization
UPDATE STATISTICS ON WA_OCR_LOG WITH FULLSCAN;
UPDATE STATISTICS ON WA_STATUS_CODE WITH FULLSCAN;
UPDATE STATISTICS ON WA_ERROR_CODE WITH FULLSCAN;


-- ============================================================================
-- Sample Insert (for testing)
-- ============================================================================

-- INSERT INTO WA_OCR_LOG (
--     CORRELATION_ID,
--     MESSAGE_ID,
--     SENDER_HASH,
--     MEDIA_TYPE,
--     MEDIA_SIZE_KB,
--     INVOICE_NO,
--     VENDOR_NAME_SHORT,
--     OCR_CONFIDENCE,
--     OCR_METHOD,
--     OCR_STATUS,
--     VENDOR_CODE,
--     VENDOR_MATCH_CONF,
--     PO_NO,
--     GR_TOTAL,
--     IR_TOTAL,
--     OPEN_AMOUNT,
--     GRIR_STATUS,
--     PROCESS_MS,
--     FINAL_STATUS,
--     CLIENT_IP
-- ) VALUES (
--     '550e8400-e29b-41d4-a716-446655440000',
--     'wamid.HBgNMTIzNDU2Nzg5MDA=',
--     'a1b2c3d4e5f6g7h8',
--     'application/pdf',
--     1024,
--     'INV-2024-001',
--     'ABC TRADING PVT LTD',
--     95,
--     'L1_TEXT',
--     1,  -- SUCCESS
--     '1000001',
--     95,
--     '4500001234',
--     5000.00,
--     5000.00,
--     0.00,
--     'FULLY_MATCHED',
--     12500,
--     1,  -- SUCCESS
--     '192.168.1.1'
-- );


-- ============================================================================
-- Query Examples
-- ============================================================================

-- Get today's statistics
-- SELECT 
--     COUNT(*) as total_requests,
--     SUM(CASE WHEN FINAL_STATUS = 1 THEN 1 ELSE 0 END) as success_count,
--     SUM(CASE WHEN FINAL_STATUS != 1 THEN 1 ELSE 0 END) as failure_count,
--     AVG(PROCESS_MS) as avg_process_ms,
--     AVG(OCR_CONFIDENCE) as avg_ocr_confidence
-- FROM WA_OCR_LOG
-- WHERE CREATED_AT >= CURRENT_DATE;

-- Get failure reasons
-- SELECT 
--     ERROR_CODE,
--     ERROR_DESC,
--     COUNT(*) as count
-- FROM VW_WA_OCR_LOG_DASHBOARD
-- WHERE FINAL_STATUS_TYPE = 'FAILURE'
--   AND CREATED_AT >= ADD_DAYS(CURRENT_DATE, -7)
-- GROUP BY ERROR_CODE, ERROR_DESC
-- ORDER BY count DESC;

-- Get OCR method distribution
-- SELECT 
--     OCR_METHOD,
--     COUNT(*) as count,
--     AVG(OCR_CONFIDENCE) as avg_confidence,
--     AVG(PROCESS_MS) as avg_process_time
-- FROM WA_OCR_LOG
-- WHERE CREATED_AT >= ADD_DAYS(CURRENT_DATE, -30)
-- GROUP BY OCR_METHOD;
