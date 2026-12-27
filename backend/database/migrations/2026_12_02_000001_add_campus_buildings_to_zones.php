<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Halls and buildings of a campus zone (spec 09 "New / edit address": "for campus: hall/building
 * picker"). A JSON list of names kept by the admin; the app offers them when a pin lands in the
 * campus, and falls back to free text while the list is empty.
 */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('zones', function (Blueprint $table) {
            $table->jsonb('campus_buildings')->nullable()->after('is_campus');
        });
    }

    public function down(): void
    {
        Schema::table('zones', function (Blueprint $table) {
            $table->dropColumn('campus_buildings');
        });
    }
};
