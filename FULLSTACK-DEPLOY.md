# Full-stack application deployment

The full-stack React + Express application is stored in `the-code-house-fullstack.zip`. Render uses `deploy-codehouse.sh` to extract it, switch Prisma to PostgreSQL, build the React frontend, and run the Express API serving the frontend and API from one origin.

## Render service configuration

- Runtime: Node
- Region: Singapore
- Root directory: repository root
- Build command: `bash deploy-codehouse.sh build`
- Start command: `bash deploy-codehouse.sh start`
- Health check: `/api/health`

Required environment variables:
- `DATABASE_URL`: Render PostgreSQL internal connection URL
- `JWT_SECRET`: a unique secret with at least 24 characters
- `ADMIN_NAME`: initial administrator display name
- `ADMIN_EMAIL`: initial administrator email
- `ADMIN_PASSWORD`: strong initial password
- `NODE_ENV=production`

Render supplies `PORT`.

## Preview database warning

The initial preview database uses Render's free PostgreSQL tier. It expires 30 days after creation (January 23, 2027 for this deployment). Upgrade it before expiry to preserve access to records. Render's free database does not include automated backups. Do not use this temporary database for important production records.

## Application modules

Public website: home, services, courses, projects, about, contact and appointments.

Admin workspace: dashboard, enquiry CRM, services, courses/syllabus, projects, students, batches, payments, appointments, blog, testimonials, website settings and reports/CSV export.

The starter admin uses a single administrator role. Add granular permissions before sharing staff logins.
