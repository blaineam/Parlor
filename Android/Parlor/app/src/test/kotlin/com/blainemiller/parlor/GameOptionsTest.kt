package com.blainemiller.parlor

import com.blainemiller.parlor.settings.*
import org.junit.Assert.*
import org.junit.Test
import java.io.File

class GameOptionsTest {
    private val catalog = CoreCatalog.parse("""{"dynamic":false,"categories":[],"options":[
        {"key":"a","desc":"A","default":"x","value":"x","values":[{"value":"x","label":"X"},{"value":"y","label":"Y"}],"apply":"live"},
        {"key":"b","desc":"B","default":"p","value":"p","values":[{"value":"p","label":"P"},{"value":"q","label":"Q"}],"apply":"restart"}]}""")!!

    @Test fun gameOverridesCoreWhichOverridesDefault() {
        assertEquals("x" to OptionSource.DEFAULT, effectiveOption(emptyMap(), emptyMap(), "a", "x"))
        assertEquals("y" to OptionSource.CORE, effectiveOption(mapOf("a" to "y"), emptyMap(), "a", "x"))
        assertEquals("z" to OptionSource.GAME, effectiveOption(mapOf("a" to "y"), mapOf("a" to "z"), "a", "x"))
    }

    @Test fun onlyStartOnlyOptionsChangedThisVisitAskForARestart() {
        assertEquals(emptyList<String>(), restartNeeded(catalog, listOf("a")).map { it.key })
        assertEquals(listOf("b"), restartNeeded(catalog, listOf("a", "b")).map { it.key })
        assertTrue(restartNeeded(null, listOf("b")).isEmpty())
    }

    @Test fun storeKeepsGameValuesBesideCoreValues() {
        val d = File.createTempFile("gameopts", "").also { it.delete(); it.mkdirs() }
        val s = CoreOptionStore(d)
        s.set("fceumm", null, "a", "y"); s.set("fceumm", "g1", "a", "z"); s.set("fceumm", "g1", "b", "q")
        assertEquals(mapOf("a" to "z", "b" to "q"), s.resolved("fceumm", "g1"))
        assertEquals(mapOf("a" to "y"), s.resolved("fceumm", "g2"))
        s.clear("fceumm", "g1", "a")
        assertEquals("y", s.resolved("fceumm", "g1")["a"])
        assertEquals(mapOf("a" to "y"), s.user("fceumm"))
    }
}
