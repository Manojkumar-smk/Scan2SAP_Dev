"""
Job Definitions and Processing Logic
Contains the actual job functions that process invoices
"""

import os
import logging
import time
import requests
from typing import Dict, Optional
from datetime import datetime
from hdbcli import dbapi
import tempfile

logger = logging.getLogger(__name__)

# Configuration
WHATSAPP_API_URL = 'https://graph.facebook.com/v18.0'
WHATSAPP_API_TOKEN = os.getenv('WHATSAPP_API_TOKEN')
WHATSAPP_PHONE_NUMBER_ID = os.getenv('WHATSAPP_PHONE_NUMBER_ID')

OCR_SERVICE_URL = os.getenv('OCR_SERVICE_URL', 'http://localhost:8080')

SAP_HANA_HOST = os.getenv('SAP_HANA_HOST')
SAP_HANA_PORT = int(os.getenv('SAP_HANA_PORT', 30015))
SAP_HANA_USER = os.getenv('SAP_HANA_USER')
SAP_HANA_PASSWORD = os.getenv('SAP_HANA_PASSWORD')


class InvoiceJobProcessor:
    """
    Processes invoice jobs
    This class contains all the business logic for invoice processing
    """
    
    def __init__(self):
        self.whatsapp_api_url = WHATSAPP_API_URL
        self.whatsapp_token = WHATSAPP_API_TOKEN
        self.phone_id = WHATSAPP_PHONE_NUMBER_ID
        self.ocr_service_url = OCR_SERVICE_URL
    
    def download_whatsapp_media(self, media_id: str) -> bytes:
        """
        Download media from WhatsApp
        
        Args:
            media_id: WhatsApp media ID
            
        Returns:
            Media file content as bytes
        """
        headers = {'Authorization': f'Bearer {self.whatsapp_token}'}
        
        # Step 1: Get media URL
        logger.info(f"Getting media URL for: {media_id}")
        url_response = requests.get(
            f'{self.whatsapp_api_url}/{media_id}',
            headers=headers,
            timeout=10
        )
        url_response.raise_for_status()
        media_url = url_response.json()['url']
        
        # Step 2: Download media
        logger.info(f"Downloading media from: {media_url}")
        media_response = requests.get(
            media_url,
            headers=headers,
            timeout=30,
            stream=True
        )
        media_response.raise_for_status()
        
        return media_response.content
    
    def call_ocr_service(self, pdf_content: bytes, filename: str) -> Dict:
        """
        Call OCR microservice to process invoice
        
        Args:
            pdf_content: PDF file content
            filename: Original filename
            
        Returns:
            OCR result dictionary
        """
        logger.info(f"Calling OCR service for: {filename}")
        
        files = {
            'file': (filename, pdf_content, 'application/pdf')
        }
        
        response = requests.post(
            f'{self.ocr_service_url}/ocr/process',
            files=files,
            timeout=120  # OCR can take time
        )
        response.raise_for_status()
        
        result = response.json()
        logger.info(
            f"OCR completed: success={result['success']}, "
            f"level={result.get('level_used')}"
        )
        
        return result
    
    def query_sap_grir_status(
        self, 
        invoice_number: str, 
        vendor_name: Optional[str] = None
    ) -> Dict:
        """
        Query SAP HANA for GRIR status
        
        Args:
            invoice_number: Invoice number from OCR
            vendor_name: Optional vendor name
            
        Returns:
            GRIR status dictionary
        """
        logger.info(f"Querying SAP HANA for invoice: {invoice_number}")
        
        try:
            # Connect to SAP HANA
            conn = dbapi.connect(
                address=SAP_HANA_HOST,
                port=SAP_HANA_PORT,
                user=SAP_HANA_USER,
                password=SAP_HANA_PASSWORD
            )
            
            cursor = conn.cursor()
            
            # Query invoice with GRIR analysis
            query = """
                SELECT 
                    r.BELNR as INVOICE_DOC,
                    r.GJAHR as FISCAL_YEAR,
                    r.LIFNR as VENDOR_CODE,
                    r.XBLNR as REFERENCE_DOC,
                    r.BLDAT as DOCUMENT_DATE,
                    r.RMWWR as GROSS_AMOUNT,
                    r.WAERS as CURRENCY,
                    COUNT(DISTINCT s.BUZEI) as TOTAL_ITEMS,
                    SUM(CASE 
                        WHEN e.BEWTP = 'E' AND e.MENGE = s.MENGE 
                        THEN 1 ELSE 0 
                    END) as MATCHED_ITEMS
                FROM RBKP r
                LEFT JOIN RSEG s 
                    ON r.BELNR = s.BELNR 
                    AND r.GJAHR = s.GJAHR
                LEFT JOIN EKBE e 
                    ON s.EBELN = e.EBELN 
                    AND s.EBELP = e.EBELP
                    AND e.VGABE = '1'
                WHERE (r.XBLNR = ? OR r.BELNR = ?)
                GROUP BY 
                    r.BELNR, r.GJAHR, r.LIFNR, 
                    r.XBLNR, r.BLDAT, r.RMWWR, r.WAERS
            """
            
            cursor.execute(query, (invoice_number, invoice_number))
            result = cursor.fetchone()
            
            cursor.close()
            conn.close()
            
            if not result:
                logger.warning(f"Invoice not found in SAP: {invoice_number}")
                return {
                    'status': 'NOT_FOUND',
                    'message': f'Invoice {invoice_number} not found in SAP system'
                }
            
            # Parse result
            total_items = result[7] or 0
            matched_items = result[8] or 0
            
            # Determine GRIR status
            if matched_items == total_items and total_items > 0:
                grir_status = 'FULLY_MATCHED'
                message = 'All items have matching goods receipts'
            elif matched_items > 0:
                grir_status = 'PARTIALLY_MATCHED'
                message = f'{matched_items}/{total_items} items matched'
            else:
                grir_status = 'NOT_MATCHED'
                message = 'No matching goods receipts found'
            
            logger.info(f"GRIR status: {grir_status} ({matched_items}/{total_items})")
            
            return {
                'status': 'FOUND',
                'invoice_doc': result[0],
                'fiscal_year': result[1],
                'vendor_code': result[2],
                'reference_doc': result[3],
                'document_date': str(result[4]) if result[4] else None,
                'gross_amount': float(result[5]) if result[5] else 0.0,
                'currency': result[6],
                'total_items': total_items,
                'matched_items': matched_items,
                'grir_status': grir_status,
                'message': message
            }
            
        except Exception as e:
            logger.error(f"SAP query error: {e}")
            return {
                'status': 'ERROR',
                'message': f'Database error: {str(e)}'
            }
    
    def send_whatsapp_message(self, to_phone: str, message: str):
        """
        Send message via WhatsApp Business API
        
        Args:
            to_phone: Recipient phone number
            message: Message text
        """
        logger.info(f"Sending WhatsApp message to: {to_phone}")
        
        headers = {
            'Authorization': f'Bearer {self.whatsapp_token}',
            'Content-Type': 'application/json'
        }
        
        data = {
            'messaging_product': 'whatsapp',
            'to': to_phone,
            'type': 'text',
            'text': {'body': message}
        }
        
        response = requests.post(
            f'{self.whatsapp_api_url}/{self.phone_id}/messages',
            headers=headers,
            json=data,
            timeout=10
        )
        response.raise_for_status()
        
        logger.info(f"✓ Message sent successfully to {to_phone}")
    
    def format_response_message(
        self,
        invoice_number: str,
        vendor_name: Optional[str],
        grir_data: Dict,
        ocr_data: Dict,
        processing_time: float
    ) -> str:
        """
        Format final WhatsApp response message
        
        Args:
            invoice_number: Invoice number
            vendor_name: Vendor name (optional)
            grir_data: GRIR query result
            ocr_data: OCR result
            processing_time: Total processing time in seconds
            
        Returns:
            Formatted message string
        """
        if grir_data['status'] == 'NOT_FOUND':
            return (
                f"❌ *Invoice Not Found*\n\n"
                f"Invoice: {invoice_number}\n"
                f"Status: Not found in SAP system\n\n"
                f"⏱ Processed in {processing_time:.1f}s"
            )
        
        if grir_data['status'] == 'ERROR':
            return (
                f"⚠️ *Processing Error*\n\n"
                f"Invoice: {invoice_number}\n"
                f"Error: {grir_data['message']}\n\n"
                f"⏱ Processed in {processing_time:.1f}s"
            )
        
        # Format successful response
        status_emoji = {
            'FULLY_MATCHED': '✅',
            'PARTIALLY_MATCHED': '⚠️',
            'NOT_MATCHED': '❌'
        }
        
        emoji = status_emoji.get(grir_data['grir_status'], '📋')
        
        # OCR level info
        level_labels = {
            'level1_direct': '📄 Direct extraction',
            'level2_inhouse': '🔍 OCR processing',
            'level3_google': '☁️ Google Document AI',
            'level3_azure': '☁️ Azure Form Recognizer',
            'level3_aws': '☁️ AWS Textract'
        }
        
        ocr_method = level_labels.get(
            ocr_data.get('level_used', ''),
            '📋 Standard processing'
        )
        
        message = f"""{emoji} *Invoice GRIR Status*

📄 *Invoice:* {invoice_number}
📅 *Date:* {grir_data.get('document_date', 'N/A')}
💰 *Amount:* {grir_data['gross_amount']:.2f} {grir_data['currency']}
🏢 *Vendor:* {vendor_name or grir_data.get('vendor_code', 'N/A')}

*GRIR Status:* {grir_data['grir_status']}
{grir_data['message']}

📊 *Details:*
• Total Items: {grir_data['total_items']}
• Matched Items: {grir_data['matched_items']}
• Pending: {grir_data['total_items'] - grir_data['matched_items']}

{ocr_method}
⏱ Processed in {processing_time:.1f}s
"""
        
        return message


# ============================================================================
# RQ Job Functions (These are called by RQ workers)
# ============================================================================

def process_invoice_job(job_data: Dict) -> Dict:
    """
    Main job function for processing invoices
    This function is called by RQ workers
    
    Args:
        job_data: Dictionary containing:
            - message_id: WhatsApp message ID
            - from_phone: Sender phone number
            - media_id: WhatsApp media ID
            - filename: Original filename
            - timestamp: Job creation timestamp
    
    Returns:
        Dictionary with processing result
    """
    start_time = time.time()
    
    message_id = job_data['message_id']
    from_phone = job_data['from_phone']
    media_id = job_data['media_id']
    filename = job_data.get('filename', 'invoice.pdf')
    
    logger.info(f"[Job Start] Processing invoice job: {message_id}")
    logger.info(f"From: {from_phone}, Media: {media_id}")
    
    processor = InvoiceJobProcessor()
    
    try:
        # Step 1: Download PDF from WhatsApp
        logger.info("Step 1: Downloading invoice from WhatsApp")
        pdf_content = processor.download_whatsapp_media(media_id)
        logger.info(f"✓ Downloaded {len(pdf_content)} bytes")
        
        # Step 2: Process with OCR
        logger.info("Step 2: Processing invoice with OCR")
        ocr_result = processor.call_ocr_service(pdf_content, filename)
        
        if not ocr_result['success']:
            error_msg = (
                "❌ *OCR Failed*\n\n"
                "Could not extract invoice details.\n"
                "Please ensure the PDF is clear and readable."
            )
            processor.send_whatsapp_message(from_phone, error_msg)
            
            return {
                'status': 'failed',
                'reason': 'ocr_failed',
                'message_id': message_id,
                'processing_time': time.time() - start_time
            }
        
        invoice_number = ocr_result['invoice_number']
        vendor_name = ocr_result.get('vendor_name')
        
        logger.info(f"✓ OCR success: {invoice_number} (vendor: {vendor_name})")
        
        # Step 3: Query SAP HANA for GRIR status
        logger.info("Step 3: Querying SAP HANA for GRIR status")
        grir_result = processor.query_sap_grir_status(
            invoice_number,
            vendor_name
        )
        
        # Step 4: Format and send response
        logger.info("Step 4: Sending WhatsApp response")
        processing_time = time.time() - start_time
        
        response_message = processor.format_response_message(
            invoice_number,
            vendor_name,
            grir_result,
            ocr_result,
            processing_time
        )
        
        processor.send_whatsapp_message(from_phone, response_message)
        
        logger.info(
            f"[Job Complete] Invoice {invoice_number} processed "
            f"in {processing_time:.1f}s"
        )
        
        return {
            'status': 'success',
            'message_id': message_id,
            'invoice_number': invoice_number,
            'grir_status': grir_result.get('grir_status'),
            'processing_time': processing_time,
            'timestamp': datetime.utcnow().isoformat()
        }
        
    except requests.RequestException as e:
        logger.error(f"Network error during job processing: {e}")
        
        # Send error message to user
        try:
            error_msg = (
                f"⚠️ *Processing Error*\n\n"
                f"Network error occurred.\n"
                f"Please try again later."
            )
            processor.send_whatsapp_message(from_phone, error_msg)
        except:
            pass  # Don't fail if error message can't be sent
        
        # Re-raise to trigger RQ retry
        raise
    
    except Exception as e:
        logger.error(f"Unexpected error during job processing: {e}", exc_info=True)
        
        # Send error message to user
        try:
            error_msg = (
                f"❌ *Processing Failed*\n\n"
                f"An unexpected error occurred.\n"
                f"Error: {str(e)}"
            )
            processor.send_whatsapp_message(from_phone, error_msg)
        except:
            pass
        
        return {
            'status': 'failed',
            'reason': 'unexpected_error',
            'error': str(e),
            'message_id': message_id,
            'processing_time': time.time() - start_time
        }


# ============================================================================
# Test/Debug Functions
# ============================================================================

def test_job(message: str) -> Dict:
    """
    Simple test job for debugging
    
    Args:
        message: Test message
        
    Returns:
        Test result
    """
    logger.info(f"Test job executing with message: {message}")
    time.sleep(2)  # Simulate work
    return {
        'status': 'success',
        'message': f'Processed: {message}',
        'timestamp': datetime.utcnow().isoformat()
    }


if __name__ == "__main__":
    # Test job processor
    import sys
    import json
    
    logging.basicConfig(level=logging.INFO)
    
    # Sample test data
    test_data = {
        'message_id': 'test_msg_123',
        'from_phone': '+1234567890',
        'media_id': 'test_media_id',
        'filename': 'test_invoice.pdf',
        'timestamp': datetime.utcnow().isoformat()
    }
    
    print("\n" + "="*50)
    print("Testing Job Processor (DRY RUN)")
    print("="*50)
    print(f"Job data: {json.dumps(test_data, indent=2)}")
    print("="*50 + "\n")
    
    print("Note: This is a dry run. Actual processing requires:")
    print("  1. WhatsApp API credentials")
    print("  2. OCR service running")
    print("  3. SAP HANA connection")
    print("\nUse 'worker.py' to run actual jobs from Redis queue.")
