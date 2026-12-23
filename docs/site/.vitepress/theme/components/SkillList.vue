<script setup lang="ts">
import { data as skills } from '../skills.data'
</script>

<template>
  <p v-if="skills.length === 0" class="skill-none">
    This build of the site found no skills in <code>sdk/skills</code>.
  </p>
  <dl v-else class="skill-list">
    <template v-for="skill in skills" :key="skill.name">
      <dt><code>{{ skill.name }}</code></dt>
      <dd>{{ skill.description }}</dd>
    </template>
  </dl>
</template>
