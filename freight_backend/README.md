# TruckRequest Marketplace — Backend (Django + DRF)
# git push origin HEAD:master
The hub that the Flutter mobile app and the Django web dashboard both talk to.
A two-sided trucking marketplace: shippers post loads, drivers bid their own
price (inDrive-style), the shipper accepts a bid, and a trip runs through
pickup → live tracking → proof-of-delivery → escrow release → ratings.

## Stack
- Django 5 + Django REST Framework
- JWT auth (SimpleJWT) with role baked into the token
- SQLite for dev (swap to PostgreSQL + PostGIS for geospatial queries)
- Custom `User` model with roles: shipper / driver / fleet_owner / admin

## Run it

```bash
py -3.12 -m venv .venv312                         # Windows
.venv312\Scripts\activate
pip install -r requirements.txt
python manage.py makemigrations accounts marketplace
python manage.py migrate
python manage.py createsuperuser        # for the /admin/ panel
python manage.py runserver 0.0.0.0:8000
```

API base: `http://localhost:8000/api/`
Admin panel: `http://localhost:8000/admin/`

> On a physical phone, point the Flutter app at your machine's LAN IP
> (e.g. `http://192.168.1.20:8000/api/`). On the Android emulator use
> `http://10.0.2.2:8000/api/`.

## Auth
| Method | Endpoint | Body | Notes |
|---|---|---|---|
| POST | `/api/auth/register/` | username, password, role, phone, company_name | Public |
| POST | `/api/auth/login/` | username, password | Returns access, refresh, user{} |
| POST | `/api/auth/refresh/` | refresh | New access token |
| GET/PATCH | `/api/auth/me/` | — | Current profile |

Send `Authorization: Bearer <access>` on every protected call.

## Loads (shipper creates, driver browses)
| Method | Endpoint | Role | Purpose |
|---|---|---|---|
| GET | `/api/loads/` | any | Role-aware list (driver sees open loads) |
| GET | `/api/loads/?status=open&required_truck_type=flatbed` | any | Filter |
| POST | `/api/loads/` | shipper | Create a load |
| GET | `/api/loads/mine/` | shipper | My loads |
| GET | `/api/loads/{id}/bids/` | shipper | Bids on my load |

## Bids (driver offers, shipper accepts)
| Method | Endpoint | Role | Purpose |
|---|---|---|---|
| POST | `/api/bids/` | driver | Bid on a load (load, price, eta_hours, note, vehicle) |
| GET | `/api/bids/mine/` | driver | My bids |
| POST | `/api/bids/{id}/accept/` | shipper | Accept → creates Trip, rejects other bids, opens escrow |

## Trips (lifecycle)
| Method | Endpoint | Role | Purpose |
|---|---|---|---|
| GET | `/api/trips/` | both | My trips |
| POST | `/api/trips/{id}/update_status/` | driver | picked_up / in_transit / delivered |
| POST | `/api/trips/{id}/ping/` | driver | Stream GPS {lat, lng} |
| GET | `/api/trips/{id}/track/` | both | Latest location + breadcrumb history |
| POST | `/api/trips/{id}/pod/` | driver | Upload proof of delivery (multipart: photo, received_by) |
| POST | `/api/trips/{id}/complete/` | shipper | Confirm delivery → release escrow |
| POST | `/api/trips/{id}/rate/` | both | Rate the other party {score 1-5, comment} |

## Vehicles
| Method | Endpoint | Role |
|---|---|---|
| GET/POST | `/api/vehicles/` | driver |

## Quick demo
`python smoke_test.py` runs the whole loop (register → bid → accept →
track → deliver → release → rate) against the in-process API client.

## Production notes
- Set `DJANGO_SECRET_KEY`, `DJANGO_DEBUG=False`, real `DJANGO_ALLOWED_HOSTS`.
- Lock CORS down to your real frontend origins.
- For "trucks within X km" queries, move to PostgreSQL + PostGIS and use
  geography fields instead of plain lat/lng floats.
- Add a real escrow integration (Paynow / EcoCash API) where the Payment
  model currently just tracks status.
