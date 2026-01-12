-- ============================================================================
-- SAP HANA Cloud - Main Logging Tables
-- File: 01_create_tables.sql
-- Purpose: Create main WA_OCR_LOG table with memory optimization
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Table: WA_OCR_LOG
-- Description: Main audit log for WhatsApp OCR processing
-- Memory Optimization: Column store, short data types, indexes
-- Estimated Size: ~300 bytes per record (compressed)
-- ============================================================================

CREATE COLUMN TABLE WA_OCR_LOG (
    -- Primary Key
    LOG_ID BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    
    -- Timestamps
    CREATED_AT TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UPDATED_AT TIMESTAMP,
    
    -- Correlation Tracking
    CORRELATION_ID NVARCHAR(36) NOT NULL,     -- UUID for tracing
    MESSAGE_ID NVARCHAR(50) NOT NULL,         -- WhatsApp message ID
    
    -- Sender Information (Privacy: Hashed)
    SENDER_HASH NVARCHAR(16) NOT NULL,        -- SHA256 first 16 chars
    
    -- Media Information
    MEDIA_TYPE NVARCHAR(20),                  -- 'pdf', 'image/jpeg', etc.
    MEDIA_SIZE_KB INTEGER,                    -- File size in KB
    
    -- OCR Extraction Results
    INVOICE_NO NVARCHAR(30),                  -- Extracted invoice number
    VENDOR_NAME_SHORT NVARCHAR(50),           -- Truncated vendor name (no full text)
    OCR_CONFIDENCE TINYINT,                   -- 0-100 confidence score
    OCR_METHOD NVARCHAR(10),                  -- 'L1_TEXT', 'L2_OCR', 'L3_PAID'
    OCR_STATUS TINYINT NOT NULL,              -- Status code (see lookup table)
    
    -- Vendor Resolution Results
    VENDOR_CODE NVARCHAR(10),                 -- SAP vendor code
    VENDOR_MATCH_CONF TINYINT,                -- 0-100 vendor match confidence
    
    -- GRIR Information
    PO_NO NVARCHAR(10),                       -- Purchase order number
    GR_TOTAL DECIMAL(15,2),                   -- Goods receipt total amount
    IR_TOTAL DECIMAL(15,2),                   -- Invoice receipt total amount
    OPEN_AMOUNT DECIMAL(15,2),                -- Open/unmatched amount
    GRIR_STATUS NVARCHAR(20),                 -- 'FULLY_MATCHED', 'PARTIALLY_MATCHED', etc.
    
    -- Processing Metrics
    PROCESS_MS INTEGER,                       -- Total processing time in milliseconds
    FINAL_STATUS TINYINT NOT NULL,            -- Final status code
    
    -- Error Tracking
    ERROR_CODE NVARCHAR(20),                  -- Short error code (see lookup)
    ERROR_MSG_SHORT NVARCHAR(200),            -- Truncated error message (no full stack trace)
    
    -- Security Audit
    CLIENT_IP NVARCHAR(45),                   -- Client IP (IPv4/IPv6)
    
    -- Performance Indexes
    INDEX IDX_CREATED_AT (CREATED_AT DESC),
    INDEX IDX_CORRELATION_ID (CORRELATION_ID),
    INDEX IDX_MESSAGE_ID (MESSAGE_ID),
    INDEX IDX_FINAL_STATUS (FINAL_STATUS),
    INDEX IDX_INVOICE_NO (INVOICE_NO),
    INDEX IDX_VENDOR_CODE (VENDOR_CODE)
) 
UNLOAD PRIORITY 5         -- Auto-unload priority for memory management
AUTO MERGE;               -- Auto-merge delta store for better compression

COMMENT ON TABLE WA_OCR_LOG IS 'WhatsApp OCR processing audit log - memory optimized';

-- Grant permissions
GRANT SELECT ON WA_OCR_LOG TO CAP_SERVICE_USER;
GRANT INSERT, UPDATE ON WA_OCR_LOG TO WORKER_SERVICE_USER;

-- Update statistics for query optimization
UPDATE STATISTICS ON WA_OCR_LOG WITH FULLSCAN;
