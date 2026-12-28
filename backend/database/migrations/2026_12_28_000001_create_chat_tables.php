<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * In-app chat (spec 03 "Chat", ADR 0004): order chats between the customer and the store or
 * the rider, and support chats with WeGoDeliva. Messages are written through Laravel only and
 * broadcast on Supabase Realtime; history stays here for moderation and disputes.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('conversations', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique();
            // order_customer_vendor | order_customer_rider | support
            $table->string('kind', 24);
            $table->foreignId('order_id')->nullable()->constrained()->cascadeOnDelete();
            // Support chats: the person who asked for help.
            $table->foreignId('user_id')->nullable()->constrained()->restrictOnDelete();
            // Order chats: the rider it was opened with (a reassigned rider gets a new chat).
            $table->foreignId('rider_id')->nullable()->constrained('users')->restrictOnDelete();
            $table->string('status', 8)->default('open');
            $table->timestamp('closed_at')->nullable();
            $table->timestamp('last_message_at', 6)->nullable();
            $table->timestamps();
            $table->index(['user_id', 'kind', 'status']);
            $table->index(['kind', 'status', 'last_message_at']);
        });
        DB::statement("create unique index conversations_order_vendor_unique on conversations (order_id) where kind = 'order_customer_vendor'");
        DB::statement("create unique index conversations_order_rider_unique on conversations (order_id, rider_id) where kind = 'order_customer_rider'");

        // Who has read up to when; one row per person who has taken part or opened the chat.
        Schema::create('conversation_participants', function (Blueprint $table) {
            $table->id();
            $table->foreignId('conversation_id')->constrained()->cascadeOnDelete();
            $table->foreignId('user_id')->constrained()->restrictOnDelete();
            // customer | vendor | rider | support
            $table->string('role', 12);
            // Microseconds: a reply in the same second as a read must still count as unread.
            $table->timestamp('last_read_at', 6)->nullable();
            $table->timestamps();
            $table->unique(['conversation_id', 'user_id']);
        });

        Schema::create('messages', function (Blueprint $table) {
            $table->id();
            $table->uuid('uuid')->unique();
            $table->foreignId('conversation_id')->constrained()->cascadeOnDelete();
            $table->foreignId('sender_user_id')->constrained('users')->restrictOnDelete();
            $table->string('sender_role', 12);
            $table->text('body')->nullable();
            // Private storage under chat/{sender uuid}/.
            $table->string('attachment_path', 255)->nullable();
            // Contains a phone number or a link: kept, but listed for moderation (spec 03).
            $table->boolean('flagged')->default(false);
            $table->timestamp('created_at', 6);
            $table->softDeletes();
            $table->index(['conversation_id', 'id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('messages');
        Schema::dropIfExists('conversation_participants');
        Schema::dropIfExists('conversations');
    }
};
