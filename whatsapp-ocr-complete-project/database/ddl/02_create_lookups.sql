-- ============================================================================
-- SAP HANA Cloud - Lookup Tables
-- File: 02_create_lookups.sql
-- Purpose: Create status and error code lookup tables to reduce memory
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Table: WA_STATUS_CODE
-- Description: Status code lookup table
-- Purpose: Reduces memory by using TINYINT codes instead of strings
-- ============================================================================

CREATE COLUMN TABLE WA_STATUS_CODE (
    STATUS_CODE TINYINT PRIMARY KEY,
    STATUS_NAME NVARCHAR(30) NOT NULL,
    STATUS_DESC NVARCHAR(100),
    STATUS_TYPE NVARCHAR(20) NOT NULL       -- 'SUCCESS', 'FAILURE', 'PENDING'
);

-- Insert standard status codes
INSERT INTO WA_STATUS_CODE VALUES (0, 'PENDING', 'Job queued, not yet processed', 'PENDING');
INSERT INTO WA_STATUS_CODE VALUES (1, 'SUCCESS', 'Successfully processed and sent', 'SUCCESS');
INSERT INTO WA_STATUS_CODE VALUES (2, 'OCR_FAILED', 'OCR extraction failed', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (3, 'VENDOR_NOT_FOUND', 'Vendor not found in SAP', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (4, 'INVOICE_NOT_FOUND', 'Invoice not found in SAP', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (5, 'RATE_LIMITED', 'Rate limit exceeded', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (6, 'INVALID_FILE', 'Invalid file type or size', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (7, 'PROCESSING_ERROR', 'Unexpected processing error', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (8, 'SIGNATURE_FAILED', 'Signature verification failed', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (9, 'DUPLICATE_REJECTED', 'Duplicate message rejected', 'FAILURE');
INSERT INTO WA_STATUS_CODE VALUES (10, 'TIMEOUT', 'Processing timeout exceeded', 'FAILURE');

COMMENT ON TABLE WA_STATUS_CODE IS 'Status code lookup table for WA_OCR_LOG';


-- ----------------------------------------------------------------------------
-- Table: WA_ERROR_CODE
-- Description: Error code lookup table with retry information
-- Purpose: Categorizes errors and indicates if retry is possible
-- ============================================================================

CREATE COLUMN TABLE WA_ERROR_CODE (
    ERROR_CODE NVARCHAR(20) PRIMARY KEY,
    ERROR_DESC NVARCHAR(200) NOT NULL,
    ERROR_CATEGORY NVARCHAR(30) NOT NULL,   -- 'OCR', 'SAP', 'NETWORK', 'SECURITY'
    IS_RETRYABLE TINYINT DEFAULT 1          -- 1 = can retry, 0 = permanent failure
);

-- Insert OCR errors
INSERT INTO WA_ERROR_CODE VALUES ('OCR_NO_TEXT', 'No text extracted from document', 'OCR', 0);
INSERT INTO WA_ERROR_CODE VALUES ('OCR_LOW_CONF', 'OCR confidence too low', 'OCR', 1);
INSERT INTO WA_ERROR_CODE VALUES ('OCR_TIMEOUT', 'OCR service timeout', 'OCR', 1);
INSERT INTO WA_ERROR_CODE VALUES ('OCR_SERVICE_DOWN', 'OCR service unavailable', 'OCR', 1);

-- Insert SAP errors
INSERT INTO WA_ERROR_CODE VALUES ('VENDOR_NO_MATCH', 'No vendor match found in SAP', 'SAP', 0);
INSERT INTO WA_ERROR_CODE VALUES ('VENDOR_MULTI_MATCH', 'Multiple vendors matched', 'SAP', 0);
INSERT INTO WA_ERROR_CODE VALUES ('HANA_CONN_FAILED', 'HANA connection failed', 'SAP', 1);
INSERT INTO WA_ERROR_CODE VALUES ('HANA_QUERY_ERROR', 'HANA query execution error', 'SAP', 1);

-- Insert network errors
INSERT INTO WA_ERROR_CODE VALUES ('NETWORK_TIMEOUT', 'Network request timeout', 'NETWORK', 1);
INSERT INTO WA_ERROR_CODE VALUES ('WHATSAPP_SEND_FAIL', 'Failed to send WhatsApp message', 'NETWORK', 1);

-- Insert security errors
INSERT INTO WA_ERROR_CODE VALUES ('RATE_LIMIT_IP', 'IP rate limit exceeded', 'SECURITY', 1);
INSERT INTO WA_ERROR_CODE VALUES ('RATE_LIMIT_SENDER', 'Sender rate limit exceeded', 'SECURITY', 1);
INSERT INTO WA_ERROR_CODE VALUES ('INVALID_SIGNATURE', 'Invalid webhook signature', 'SECURITY', 0);
INSERT INTO WA_ERROR_CODE VALUES ('INVALID_FILE_TYPE', 'File type not allowed', 'SECURITY', 0);
INSERT INTO WA_ERROR_CODE VALUES ('FILE_TOO_LARGE', 'File size exceeds limit', 'SECURITY', 0);

COMMENT ON TABLE WA_ERROR_CODE IS 'Error code lookup table with retry information';


-- Grant permissions
GRANT SELECT ON WA_STATUS_CODE TO CAP_SERVICE_USER;
GRANT SELECT ON WA_ERROR_CODE TO CAP_SERVICE_USER;

-- Update statistics
UPDATE STATISTICS ON WA_STATUS_CODE WITH FULLSCAN;
UPDATE STATISTICS ON WA_ERROR_CODE WITH FULLSCAN;
