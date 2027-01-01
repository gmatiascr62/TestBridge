package com.testbridgeapp.android

import org.json.JSONArray
import org.json.JSONObject

fun JSONArray.objects(): List<JSONObject> = List(length()) { getJSONObject(it) }

fun JSONObject.text(name: String): String? = if (isNull(name)) null else getString(name)

fun JSONObject.objection(): Objection? = text("objection_reason")?.let { reason ->
    Objection(reason, getString("objection_details"), text("objection_reply"))
}
