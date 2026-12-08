# TruckRequest Messaging System

An internal messaging system for TruckRequest enabling direct messages and group conversations between users.

## Features

- **Direct Messaging** - 1-on-1 conversations between users
- **Group Chats** - Multi-user group conversations with custom names
- **Message Editing & Deletion** - Users can edit or delete their own messages
- **Read Receipts** - Track which users have read which messages
- **Unread Count** - See how many unread messages are in each conversation
- **User Roles Support** - Works seamlessly with your shipper/driver/fleet owner system
- **Marketplace Integration** - Quick messaging from loads, bids, and trips

## Marketplace Integration

## Marketplace Integration

### Quick Message from Load (Driver → Shipper)
**POST** `/api/loads/{id}/message_shipper/`

Drivers can quickly message a shipper about a specific load without creating a new conversation manually. Returns existing conversation if one already exists.

```bash
curl -X POST \
  -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/loads/1/message_shipper/

# Response: 200 (existing) or 201 (new)
{
  "id": 10,
  "participants": [...],
  "is_group": false,
  "latest_message": null,
  "unread_count": 0
}
```

### Quick Message to Driver from Load (Shipper → Driver)
**POST** `/api/loads/{id}/message_driver/`

Shippers can message a specific driver about their load. Useful for negotiation or follow-up.

**Request Body:**
```json
{
  "driver_id": 5
}
```

### Quick Message on Bid
**POST** `/api/bids/{id}/message_other/`

Both drivers and shippers can message the other party about a specific bid. Automatically determines which party to message.

```bash
curl -X POST \
  -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/bids/12/message_other/
```

### Quick Message on Trip
**POST** `/api/trips/{id}/message/`

Driver and shipper can message each other during a trip for real-time coordination.

```bash
curl -X POST \
  -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/trips/5/message/
```

---

## API Endpoints

### Conversations

#### List Conversations
- **GET** `/api/messaging/conversations/`
- Returns all conversations the authenticated user participates in
- Includes latest message preview and unread count
- Ordered by most recent activity

```bash
curl -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/messaging/conversations/
```

#### Get Conversation Details
- **GET** `/api/messaging/conversations/{id}/`
- Returns conversation with all messages
- Shows all participants and message history

```bash
curl -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/messaging/conversations/1/
```

#### Create Conversation
- **POST** `/api/messaging/conversations/`
- Creates a new DM or group chat
- For 1-on-1 chats, returns existing conversation if one already exists

**Request Body:**
```json
{
  "participant_ids": [2, 3],
  "is_group": false
}
```

**For Group Chat:**
```json
{
  "participant_ids": [2, 3, 4],
  "is_group": true,
  "group_name": "Fleet Coordination"
}
```

#### Send Message
- **POST** `/api/messaging/conversations/{id}/send_message/`
- Adds a message to a conversation

**Request Body:**
```json
{
  "content": "When will the load be ready for pickup?"
}
```

#### Mark Conversation as Read
- **POST** `/api/messaging/conversations/{id}/mark_as_read/`
- Marks all unread messages in the conversation as read

```bash
curl -X POST \
  -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/messaging/conversations/1/mark_as_read/
```

#### Get All Messages
- **GET** `/api/messaging/conversations/{id}/messages/`
- Returns all messages in a conversation

### Messages

#### Get Message
- **GET** `/api/messaging/messages/{id}/`
- Returns a specific message with read status

#### Update Message
- **PATCH** `/api/messaging/messages/{id}/`
- Users can only edit their own messages

**Request Body:**
```json
{
  "content": "Updated message content"
}
```

#### Delete Message
- **DELETE** `/api/messaging/messages/{id}/`
- Users can only delete their own messages

#### Mark Message as Read
- **POST** `/api/messaging/messages/{id}/mark_read/`
- Marks a specific message as read by the current user

```bash
curl -X POST \
  -H "Authorization: Bearer {token}" \
  http://localhost:8000/api/messaging/messages/1/mark_read/
```

## Response Examples

### Conversation List
```json
{
  "count": 5,
  "next": null,
  "previous": null,
  "results": [
    {
      "id": 1,
      "participants": [
        {
          "id": 2,
          "username": "john_driver",
          "first_name": "John",
          "last_name": "Doe",
          "role": "driver"
        },
        {
          "id": 3,
          "username": "jane_shipper",
          "first_name": "Jane",
          "last_name": "Smith",
          "role": "shipper"
        }
      ],
      "is_group": false,
      "group_name": null,
      "created_at": "2026-01-15T10:30:00Z",
      "updated_at": "2026-01-15T14:45:00Z",
      "latest_message": {
        "id": 45,
        "sender": {
          "id": 2,
          "username": "john_driver",
          "first_name": "John",
          "last_name": "Doe",
          "role": "driver"
        },
        "content": "On my way to the warehouse",
        "created_at": "2026-01-15T14:45:00Z",
        "read_count": 1
      },
      "unread_count": 0
    }
  ]
}
```

### Message Details
```json
{
  "id": 45,
  "conversation": 1,
  "sender": {
    "id": 2,
    "username": "john_driver",
    "first_name": "John",
    "last_name": "Doe",
    "role": "driver"
  },
  "content": "On my way to the warehouse",
  "created_at": "2026-01-15T14:45:00Z",
  "updated_at": "2026-01-15T14:45:00Z",
  "is_edited": false,
  "read_by": [
    {
      "user": {
        "id": 3,
        "username": "jane_shipper",
        "first_name": "Jane",
        "last_name": "Smith",
        "role": "shipper"
      },
      "read_at": "2026-01-15T14:46:00Z"
    }
  ],
  "read_count": 1
}
```

## Permission Rules

- **Authentication Required** - All endpoints require JWT authentication
- **Participant Only** - Users can only see/access conversations they're part of
- **Message Ownership** - Users can only edit/delete their own messages
- **Read Status** - Only other users' messages can be marked as read (not your own)

## Models

### Conversation
```
- id: Integer (PK)
- participants: ManyToMany(User)
- is_group: Boolean
- group_name: String (nullable)
- created_at: DateTime
- updated_at: DateTime
```

### Message
```
- id: Integer (PK)
- conversation: ForeignKey(Conversation)
- sender: ForeignKey(User)
- content: Text
- created_at: DateTime
- updated_at: DateTime
- is_edited: Boolean
```

### MessageRead
```
- id: Integer (PK)
- message: ForeignKey(Message)
- user: ForeignKey(User)
- read_at: DateTime
```

## Usage Examples

### Starting a Conversation with a Driver
```bash
# Create a DM with driver ID 5
curl -X POST \
  -H "Authorization: Bearer {token}" \
  -H "Content-Type: application/json" \
  -d '{"participant_ids": [5], "is_group": false}' \
  http://localhost:8000/api/messaging/conversations/

# Response: 201 Created (or 200 if conversation exists)
{
  "id": 10,
  "participants": [...],
  "is_group": false,
  "created_at": "2026-01-15T10:00:00Z"
}
```

### Sending a Message
```bash
# Send message to conversation 10
curl -X POST \
  -H "Authorization: Bearer {token}" \
  -H "Content-Type: application/json" \
  -d '{"content": "Is your truck available for immediate pickup?"}' \
  http://localhost:8000/api/messaging/conversations/10/send_message/

# Response: 201 Created
{
  "id": 50,
  "conversation": 10,
  "sender": {...},
  "content": "Is your truck available for immediate pickup?",
  "created_at": "2026-01-15T10:05:00Z",
  "read_count": 0
}
```

### Creating a Group Chat
```bash
# Create group for fleet coordination
curl -X POST \
  -H "Authorization: Bearer {token}" \
  -H "Content-Type: application/json" \
  -d '{
    "participant_ids": [2, 3, 4, 5],
    "is_group": true,
    "group_name": "Fleet Ops - Route 42"
  }' \
  http://localhost:8000/api/messaging/conversations/

# Response: 201 Created
```

## Database Queries

### Get conversations for a user
```python
from messaging.models import Conversation
from django.contrib.auth import get_user_model

User = get_user_model()
user = User.objects.get(pk=1)
conversations = Conversation.objects.filter(participants=user)
```

### Get unread messages
```python
from messaging.models import Message, MessageRead

user = User.objects.get(pk=1)
unread = Message.objects.filter(
    conversation__participants=user
).exclude(
    sender=user
).exclude(
    read_by__user=user
)
```

### Count unread in a conversation
```python
conversation = Conversation.objects.get(pk=1)
unread_count = conversation.messages.exclude(
    sender=request.user
).exclude(
    read_by__user=request.user
).count()
```

## Admin Interface

All models are registered in Django Admin:
- Manage conversations, view participants
- View all messages with search and filtering
- Track read receipts

## Future Enhancements

- WebSocket support for real-time messaging
- Message typing indicators
- User presence/online status
- Message attachments (images, documents)
- Message reactions (emojis)
- Search messages by content
- Message search across conversations
- Archive/mute conversations
- Message forwarding
- Pin/favorite messages

## Marketplace Integration - Complete Flow

### Driver browsing loads and messaging shipper

1. Driver gets load list: `GET /api/loads/`
2. Driver is interested in load #5
3. Driver clicks "Message Shipper" → `POST /api/loads/5/message_shipper/`
4. Conversation is created/retrieved
5. Driver can now send messages: `POST /api/messaging/conversations/{conv_id}/send_message/`

### Shipper receiving bid and messaging driver

1. Shipper views bids on load: `GET /api/loads/1/bids/`
2. Shipper wants to message driver about bid #12
3. Shipper clicks "Message Driver" → `POST /api/bids/12/message_other/` (or `POST /api/loads/1/message_driver/` with driver_id)
4. Conversation is created/retrieved
5. Can negotiate terms via messaging before accepting bid

### During Trip Coordination

1. Trip is active: `GET /api/trips/3/`
2. Driver needs to coordinate pickup time or location changes
3. Driver clicks "Message" → `POST /api/trips/3/message/`
4. Driver and shipper can communicate in real-time about trip details
5. When delivered, both parties can rate each other

## Frontend Integration Tips

For your Flutter app and web dashboard:

1. **Quick Message Buttons** - Add messaging buttons on Load, Bid, and Trip detail screens
2. **Unread Badge** - Use `unread_count` from conversation list to show location badges
3. **Read Status** - Show checkmarks (single/double) based on `read_by` status in messages
4. **Context Awareness** - When messaging from marketplace context, you already have conversation ID
5. **Deep Linking** - Consider deep links from locations to open specific conversations

Example button placement:
- Load detail page: "Message Shipper" button (for drivers)
- Load detail page: "Message Driver" action from bids (for shippers)
- Bid detail page: "Message" button (both parties)
- Trip detail page: "Message" button (both parties)
