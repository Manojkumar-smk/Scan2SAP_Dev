-- ============================================================================
-- SAP HANA Cloud View Definitions
-- Vendor Master and GRIR Status Views
-- ============================================================================

-- ----------------------------------------------------------------------------
-- View 1: VW_VENDOR_MASTER
-- Purpose: Vendor master data with normalized names for matching
-- ----------------------------------------------------------------------------

CREATE OR REPLACE VIEW VW_VENDOR_MASTER AS
SELECT 
    LFA1.LIFNR AS VENDOR_CODE,
    LFA1.NAME1 AS VENDOR_NAME,
    -- Normalized vendor name for matching
    UPPER(
        REPLACE(
            REPLACE(
                REPLACE(
                    REPLACE(TRIM(LFA1.NAME1), '.', ''),
                    ',', ''
                ),
                '-', ''
            ),
            '  ', ' '  -- Collapse multiple spaces
        )
    ) AS VENDOR_NAME_NORM,
    
    -- Additional fields for enhanced matching
    LFA1.NAME2 AS VENDOR_NAME_2,
    LFA1.NAME3 AS VENDOR_NAME_3,
    LFA1.NAME4 AS VENDOR_NAME_4,
    LFA1.STRAS AS STREET_ADDRESS,
    LFA1.ORT01 AS CITY,
    LFA1.PSTLZ AS POSTAL_CODE,
    LFA1.LAND1 AS COUNTRY,
    LFA1.STCEG AS VAT_NUMBER,
    LFA1.KTOKK AS ACCOUNT_GROUP,
    LFA1.SPERR AS DELETION_FLAG,
    LFA1.SPERM AS POSTING_BLOCK,
    LFA1.ERDAT AS CREATED_ON,
    LFA1.ERNAM AS CREATED_BY,
    LFA1.LOEVM AS DELETION_INDICATOR,
    
    -- Search helpers (for fuzzy matching)
    SOUNDEX(LFA1.NAME1) AS VENDOR_NAME_SOUNDEX,
    
    -- Ranking helper (prefer active vendors)
    CASE 
        WHEN LFA1.LOEVM = '' OR LFA1.LOEVM IS NULL THEN 10
        ELSE 0
    END AS ACTIVE_RANK
    
FROM LFA1
WHERE 
    -- Exclude deleted vendors
    (LFA1.LOEVM IS NULL OR LFA1.LOEVM = '')
    -- Exclude blocked vendors (optional - remove if needed)
    AND (LFA1.SPERR IS NULL OR LFA1.SPERR = '')
    AND (LFA1.SPERM IS NULL OR LFA1.SPERM = '')
    -- Only valid vendor codes
    AND LFA1.LIFNR IS NOT NULL
    AND LFA1.LIFNR <> ''
    -- Only records with vendor names
    AND LFA1.NAME1 IS NOT NULL
    AND LFA1.NAME1 <> '';


-- ----------------------------------------------------------------------------
-- View 2: VW_GRIR_STATUS
-- Purpose: GRIR status with vendor code, invoice reference, and line items
-- ----------------------------------------------------------------------------

CREATE OR REPLACE VIEW VW_GRIR_STATUS AS
SELECT 
    -- Invoice Header
    RBKP.BELNR AS INVOICE_DOC,
    RBKP.GJAHR AS FISCAL_YEAR,
    RBKP.LIFNR AS VENDOR_CODE,
    RBKP.XBLNR AS INVOICE_REF,
    
    -- Normalized invoice reference for matching
    UPPER(
        REPLACE(
            REPLACE(
                REPLACE(TRIM(RBKP.XBLNR), '-', ''),
                '/', ''
            ),
            ' ', ''
        )
    ) AS INVOICE_REF_NORM,
    
    RBKP.BLDAT AS DOCUMENT_DATE,
    RBKP.BUDAT AS POSTING_DATE,
    RBKP.CPUDT AS ENTRY_DATE,
    RBKP.RMWWR AS GROSS_AMOUNT,
    RBKP.WAERS AS CURRENCY,
    RBKP.XRECH AS INVOICE_INDICATOR,
    RBKP.TCODE AS TRANSACTION_CODE,
    
    -- Line Item Details
    RSEG.BUZEI AS LINE_ITEM,
    RSEG.EBELN AS PO_NUMBER,
    RSEG.EBELP AS PO_ITEM,
    RSEG.MATNR AS MATERIAL,
    RSEG.MENGE AS QUANTITY,
    RSEG.MEINS AS UNIT,
    RSEG.WRBTR AS LINE_AMOUNT,
    RSEG.SHKZG AS DEBIT_CREDIT_IND,
    
    -- GR Information (from EKBE)
    EKBE.BEWTP AS MOVEMENT_TYPE,
    EKBE.BWART AS TRANSACTION_TYPE,
    EKBE.BUDAT AS GR_POSTING_DATE,
    EKBE.MENGE AS GR_QUANTITY,
    EKBE.DMBTR AS GR_AMOUNT,
    EKBE.LFBNR AS GR_DOCUMENT,
    EKBE.LFPOS AS GR_ITEM,
    
    -- GRIR Status Calculation
    CASE 
        WHEN EKBE.BEWTP = 'E' AND EKBE.MENGE = RSEG.MENGE THEN 'FULLY_MATCHED'
        WHEN EKBE.BEWTP = 'E' AND EKBE.MENGE > 0 THEN 'PARTIALLY_MATCHED'
        WHEN EKBE.BEWTP IS NULL THEN 'NOT_MATCHED'
        ELSE 'PENDING'
    END AS GRIR_STATUS,
    
    -- Open Amount Calculation
    CASE 
        WHEN EKBE.BEWTP = 'E' THEN 
            RSEG.WRBTR - COALESCE(EKBE.DMBTR, 0)
        ELSE RSEG.WRBTR
    END AS OPEN_AMOUNT,
    
    -- Payment Information (from BSEG if needed)
    BSEG.AUGBL AS CLEARING_DOC,
    BSEG.AUGDT AS CLEARING_DATE,
    BSEG.ZFBDT AS BASELINE_DATE,
    BSEG.ZBD1T AS DAYS_DISC_1,
    BSEG.SKFBT AS DISC_AMOUNT,
    
    -- Blocking Information
    RBKP.RBSTAT AS STATUS,
    RBKP.RBSTAT AS POSTING_STATUS,
    CASE 
        WHEN RBKP.RBSTAT = '0' THEN 'BLOCKED'
        WHEN RBKP.RBSTAT = '1' THEN 'POSTED'
        WHEN RBKP.RBSTAT = '2' THEN 'DELETED'
        ELSE 'UNKNOWN'
    END AS STATUS_TEXT,
    
    -- Additional Information
    LFA1.NAME1 AS VENDOR_NAME,
    EKKO.AEDAT AS PO_CHANGE_DATE,
    
    -- Ranking for duplicate handling (prefer latest)
    ROW_NUMBER() OVER (
        PARTITION BY RBKP.LIFNR, RBKP.XBLNR 
        ORDER BY RBKP.BUDAT DESC, RBKP.CPUDT DESC
    ) AS RANK_NUM

FROM RBKP
    
-- Join Invoice Items
INNER JOIN RSEG 
    ON RBKP.BELNR = RSEG.BELNR 
    AND RBKP.GJAHR = RSEG.GJAHR

-- Join PO History (GR information)
LEFT JOIN EKBE 
    ON RSEG.EBELN = EKBE.EBELN 
    AND RSEG.EBELP = EKBE.EBELP
    AND EKBE.VGABE = '1'  -- Goods receipt
    AND EKBE.BEWTP IN ('E', 'Q')  -- GR or IR

-- Join Accounting Document (Payment info)
LEFT JOIN BSEG
    ON RBKP.BELNR = BSEG.BELNR
    AND RBKP.GJAHR = BSEG.GJAHR
    AND BSEG.KOART = 'K'  -- Vendor line item

-- Join Vendor Master
LEFT JOIN LFA1
    ON RBKP.LIFNR = LFA1.LIFNR

-- Join PO Header (for PO dates)
LEFT JOIN EKKO
    ON RSEG.EBELN = EKKO.EBELN

WHERE 
    -- Only valid invoices
    RBKP.BELNR IS NOT NULL
    AND RBKP.LIFNR IS NOT NULL
    -- Exclude deleted documents
    AND (RBKP.RBSTAT <> '2' OR RBKP.RBSTAT IS NULL)
    -- Only with reference numbers
    AND RBKP.XBLNR IS NOT NULL
    AND RBKP.XBLNR <> '';


-- ----------------------------------------------------------------------------
-- View 3: VW_GRIR_SUMMARY
-- Purpose: Aggregated GRIR status per invoice (for quick lookups)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE VIEW VW_GRIR_SUMMARY AS
SELECT 
    VENDOR_CODE,
    INVOICE_REF,
    INVOICE_REF_NORM,
    INVOICE_DOC,
    FISCAL_YEAR,
    DOCUMENT_DATE,
    POSTING_DATE,
    GROSS_AMOUNT,
    CURRENCY,
    VENDOR_NAME,
    
    -- Aggregated line item counts
    COUNT(DISTINCT LINE_ITEM) AS TOTAL_ITEMS,
    COUNT(DISTINCT CASE WHEN GRIR_STATUS = 'FULLY_MATCHED' THEN LINE_ITEM END) AS MATCHED_ITEMS,
    COUNT(DISTINCT CASE WHEN GRIR_STATUS = 'NOT_MATCHED' THEN LINE_ITEM END) AS UNMATCHED_ITEMS,
    
    -- Aggregated amounts
    SUM(LINE_AMOUNT) AS TOTAL_LINE_AMOUNT,
    SUM(CASE WHEN GRIR_STATUS = 'FULLY_MATCHED' THEN LINE_AMOUNT ELSE 0 END) AS MATCHED_AMOUNT,
    SUM(OPEN_AMOUNT) AS TOTAL_OPEN_AMOUNT,
    
    -- Overall status
    CASE 
        WHEN COUNT(DISTINCT CASE WHEN GRIR_STATUS = 'FULLY_MATCHED' THEN LINE_ITEM END) = COUNT(DISTINCT LINE_ITEM)
            THEN 'FULLY_MATCHED'
        WHEN COUNT(DISTINCT CASE WHEN GRIR_STATUS = 'FULLY_MATCHED' THEN LINE_ITEM END) > 0
            THEN 'PARTIALLY_MATCHED'
        ELSE 'NOT_MATCHED'
    END AS OVERALL_GRIR_STATUS,
    
    -- Latest PO
    MAX(PO_NUMBER) AS PRIMARY_PO,
    
    -- Payment status
    MAX(CLEARING_DOC) AS CLEARING_DOCUMENT,
    MAX(CLEARING_DATE) AS CLEARING_DATE,
    
    -- Status
    MAX(STATUS_TEXT) AS STATUS,
    
    -- For ranking
    MAX(POSTING_DATE) AS LATEST_POSTING_DATE

FROM VW_GRIR_STATUS
WHERE RANK_NUM = 1  -- Only latest record per invoice

GROUP BY 
    VENDOR_CODE,
    INVOICE_REF,
    INVOICE_REF_NORM,
    INVOICE_DOC,
    FISCAL_YEAR,
    DOCUMENT_DATE,
    POSTING_DATE,
    GROSS_AMOUNT,
    CURRENCY,
    VENDOR_NAME;


-- ----------------------------------------------------------------------------
-- Indexes for Performance
-- ----------------------------------------------------------------------------

-- Vendor Master indexes
CREATE INDEX IDX_VENDOR_NAME_NORM ON VW_VENDOR_MASTER(VENDOR_NAME_NORM);
CREATE INDEX IDX_VENDOR_CODE ON VW_VENDOR_MASTER(VENDOR_CODE);

-- GRIR Status indexes
CREATE INDEX IDX_GRIR_VENDOR_CODE ON VW_GRIR_STATUS(VENDOR_CODE, INVOICE_REF);
CREATE INDEX IDX_GRIR_INVOICE_NORM ON VW_GRIR_STATUS(VENDOR_CODE, INVOICE_REF_NORM);
CREATE INDEX IDX_GRIR_POSTING_DATE ON VW_GRIR_STATUS(POSTING_DATE DESC);

-- GRIR Summary indexes
CREATE INDEX IDX_GRIR_SUMMARY_VENDOR ON VW_GRIR_SUMMARY(VENDOR_CODE, INVOICE_REF);
CREATE INDEX IDX_GRIR_SUMMARY_NORM ON VW_GRIR_SUMMARY(VENDOR_CODE, INVOICE_REF_NORM);


-- ============================================================================
-- COMMENTS
-- ============================================================================

COMMENT ON VIEW VW_VENDOR_MASTER IS 'Vendor master data with normalized names for fuzzy matching';
COMMENT ON VIEW VW_GRIR_STATUS IS 'Detailed GRIR status with vendor code and invoice reference';
COMMENT ON VIEW VW_GRIR_SUMMARY IS 'Aggregated GRIR status per invoice for quick lookups';


-- ============================================================================
-- GRANTS (Adjust based on your user setup)
-- ============================================================================

GRANT SELECT ON VW_VENDOR_MASTER TO CAP_SERVICE_USER;
GRANT SELECT ON VW_GRIR_STATUS TO CAP_SERVICE_USER;
GRANT SELECT ON VW_GRIR_SUMMARY TO CAP_SERVICE_USER;


-- ============================================================================
-- TEST QUERIES
-- ============================================================================

-- Test vendor lookup
-- SELECT * FROM VW_VENDOR_MASTER 
-- WHERE VENDOR_NAME_NORM LIKE '%TRADING%' 
-- ORDER BY ACTIVE_RANK DESC
-- FETCH FIRST 5 ROWS ONLY;

-- Test GRIR lookup
-- SELECT * FROM VW_GRIR_SUMMARY
-- WHERE VENDOR_CODE = '1000001'
--   AND (INVOICE_REF = 'INV-2024-001' OR INVOICE_REF_NORM LIKE '%INV2024001%')
-- ORDER BY LATEST_POSTING_DATE DESC
-- FETCH FIRST 5 ROWS ONLY;
