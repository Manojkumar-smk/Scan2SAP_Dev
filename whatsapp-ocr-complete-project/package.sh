#!/bin/bash
# ============================================================================
# Package Generation Script
# Creates complete organized project package
# ============================================================================

set -e

PROJECT_NAME="whatsapp-ocr-complete-project"
OUTPUT_DIR="/mnt/user-data/outputs"
SOURCE_DIR="$OUTPUT_DIR"

echo "=========================================="
echo "WhatsApp OCR Complete Project Packager"
echo "=========================================="

# Create project structure
echo "Creating project structure..."
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME"/{database,backend-cap-service,frontend-ui5-dashboard,worker-integration,security,deployment,docs}

# Database structure
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/database"/{ddl,procedures,views,test-data}

# Backend structure
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/backend-cap-service"/{db,srv,config,test}

# Frontend structure
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/frontend-ui5-dashboard/webapp"/{controller,view,model,css,i18n,localService}

# Worker integration
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/worker-integration"/{logging,redis-integration}

# Security
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/security"/{authentication,middleware}

# Deployment
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/deployment"/{cloud-foundry,kubernetes,scripts}

# Documentation
mkdir -p "$OUTPUT_DIR/$PROJECT_NAME/docs"/{architecture,api,user-guide}

echo "✓ Project structure created"

# Copy files
echo "Copying files..."

# Database files
if [ -f "$SOURCE_DIR/hana_logging_ddl.sql" ]; then
    cp "$SOURCE_DIR/hana_logging_ddl.sql" "$OUTPUT_DIR/$PROJECT_NAME/database/ddl/01_create_tables.sql"
fi
if [ -f "$SOURCE_DIR/sap_hana_views.sql" ]; then
    cp "$SOURCE_DIR/sap_hana_views.sql" "$OUTPUT_DIR/$PROJECT_NAME/database/ddl/02_create_views.sql"
fi

# Backend files
if [ -f "$SOURCE_DIR/admin-log-schema.cds" ]; then
    cp "$SOURCE_DIR/admin-log-schema.cds" "$OUTPUT_DIR/$PROJECT_NAME/backend-cap-service/db/schema.cds"
fi
if [ -f "$SOURCE_DIR/admin-log-service.js" ]; then
    cp "$SOURCE_DIR/admin-log-service.js" "$OUTPUT_DIR/$PROJECT_NAME/backend-cap-service/srv/admin-log-service.js"
fi
if [ -f "$SOURCE_DIR/grir-service.js" ]; then
    cp "$SOURCE_DIR/grir-service.js" "$OUTPUT_DIR/$PROJECT_NAME/backend-cap-service/srv/grir-service.js"
fi

# Frontend files
if [ -f "$SOURCE_DIR/ui5-manifest.json" ]; then
    cp "$SOURCE_DIR/ui5-manifest.json" "$OUTPUT_DIR/$PROJECT_NAME/frontend-ui5-dashboard/webapp/manifest.json"
fi
if [ -f "$SOURCE_DIR/Dashboard.view.xml" ]; then
    cp "$SOURCE_DIR/Dashboard.view.xml" "$OUTPUT_DIR/$PROJECT_NAME/frontend-ui5-dashboard/webapp/view/Dashboard.view.xml"
fi

# Security files
if [ -f "$SOURCE_DIR/security_utils.py" ]; then
    cp "$SOURCE_DIR/security_utils.py" "$OUTPUT_DIR/$PROJECT_NAME/security/authentication/"
fi
if [ -f "$SOURCE_DIR/secured_webhook.py" ]; then
    cp "$SOURCE_DIR/secured_webhook.py" "$OUTPUT_DIR/$PROJECT_NAME/security/middleware/"
fi
if [ -f "$SOURCE_DIR/secured_ocr_service.py" ]; then
    cp "$SOURCE_DIR/secured_ocr_service.py" "$OUTPUT_DIR/$PROJECT_NAME/security/middleware/"
fi
if [ -f "$SOURCE_DIR/security-middleware.js" ]; then
    cp "$SOURCE_DIR/security-middleware.js" "$OUTPUT_DIR/$PROJECT_NAME/security/middleware/"
fi

# Worker integration
if [ -f "$SOURCE_DIR/enhanced_jobs.py" ]; then
    cp "$SOURCE_DIR/enhanced_jobs.py" "$OUTPUT_DIR/$PROJECT_NAME/worker-integration/logging/"
fi
if [ -f "$SOURCE_DIR/redis_queue.py" ]; then
    cp "$SOURCE_DIR/redis_queue.py" "$OUTPUT_DIR/$PROJECT_NAME/worker-integration/redis-integration/"
fi

# Deployment files
if [ -f "$SOURCE_DIR/k8s-security-deployment.yaml" ]; then
    cp "$SOURCE_DIR/k8s-security-deployment.yaml" "$OUTPUT_DIR/$PROJECT_NAME/deployment/kubernetes/"
fi
if [ -f "$SOURCE_DIR/docker-compose.yml" ]; then
    cp "$SOURCE_DIR/docker-compose.yml" "$OUTPUT_DIR/$PROJECT_NAME/deployment/"
fi

# Documentation
if [ -f "$SOURCE_DIR/ADMIN_DASHBOARD_README.md" ]; then
    cp "$SOURCE_DIR/ADMIN_DASHBOARD_README.md" "$OUTPUT_DIR/$PROJECT_NAME/docs/"
fi
if [ -f "$SOURCE_DIR/SECURITY_GUIDE.md" ]; then
    cp "$SOURCE_DIR/SECURITY_GUIDE.md" "$OUTPUT_DIR/$PROJECT_NAME/docs/"
fi
if [ -f "$SOURCE_DIR/VENDOR_ENHANCEMENT_GUIDE.md" ]; then
    cp "$SOURCE_DIR/VENDOR_ENHANCEMENT_GUIDE.md" "$OUTPUT_DIR/$PROJECT_NAME/docs/"
fi

echo "✓ Files copied"

# Create archive
echo "Creating archive..."
cd "$OUTPUT_DIR"
tar -czf "${PROJECT_NAME}.tar.gz" "$PROJECT_NAME/"
zip -r "${PROJECT_NAME}.zip" "$PROJECT_NAME/" > /dev/null 2>&1

echo "✓ Archive created"

echo "=========================================="
echo "Package generation complete!"
echo "Location: $OUTPUT_DIR/${PROJECT_NAME}.tar.gz"
echo "Location: $OUTPUT_DIR/${PROJECT_NAME}.zip"
echo "=========================================="
