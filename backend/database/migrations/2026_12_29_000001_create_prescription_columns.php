<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Pharmacy prescription orders (spec 01 "Pharmacy", spec 04 `awaiting_review`): the customer's
 * prescription files, when the pharmacy priced the order and its note, and no payment method
 * until the customer approves the price and chooses one.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('order_attachments', function (Blueprint $table) {
            $table->id();
            $table->foreignId('order_id')->constrained()->cascadeOnDelete();
            $table->string('kind', 24);
            $table->string('file_path');
            $table->foreignId('uploaded_by')->nullable()->constrained('users')->nullOnDelete();
            $table->timestamp('created_at')->useCurrent();
            $table->index(['order_id', 'kind']);
        });

        Schema::table('orders', function (Blueprint $table) {
            $table->timestamp('reviewed_at')->nullable();
            $table->text('pharmacy_note')->nullable();
            $table->string('payment_method', 16)->nullable()->change();
        });
    }

    public function down(): void
    {
        Schema::table('orders', function (Blueprint $table) {
            $table->dropColumn(['reviewed_at', 'pharmacy_note']);
        });
        Schema::dropIfExists('order_attachments');
    }
};
